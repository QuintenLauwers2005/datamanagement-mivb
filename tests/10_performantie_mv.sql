-- =====================================================================
-- 10_performantie_mv.sql
-- Uit te voeren als MIVB, NA 06_views.sql, als script (F5)
--
-- Brengt de materialized view mv_actieve_dienst iets op?
-- Het probleem van vroeger: v_actieve_dienst was een gewone view. De
-- weekdagen stonden toen nog in 7 kolommen (maandag ... zondag) en een
-- DECODE koos de juiste kolom. Oracle schatte daardoor 3 of 13 diensten
-- op een dag terwijl het er 75 zijn, en koos een slecht plan (zie
-- docs/ontwerpkeuzes.md, D5).
--
-- Nu staan de weekdagen in dienstregeling_dag en is de DECODE weg. Is de
-- materialized view dan nog nodig? Dat meten we hier.
--
-- We bootsen een gewone view na met twee tijdelijke views (_oud), net
-- zoals test 04 de indexen even weghaalt. Die rekenen precies hetzelfde
-- uit als de materialized view, maar opnieuw bij elke vraag. Dan
-- vergelijken we:
--   1. Kan de materialized view FAST ververst worden? (EXPLAIN_MVIEW)
--   2. Geven oud en nieuw hetzelfde resultaat?
--   3. De schatting: hoeveel diensten verwacht Oracle op 18/03?
--   4. Het plan van de kernquery: wordt de kernindex gebruikt?
--   5. De tijd voor 50 haltes (zelfde meetlus als test 04)
--   6. De prijs: opslag, en wat er gebeurt als je vergeet te verversen
--
-- Op het einde verdwijnen de tijdelijke views weer.
-- =====================================================================

SET SERVEROUTPUT ON

-- ---------------------------------------------------------------------
-- 0. Hoe staat de materialized view erbij?
--    Verwacht: refresh_method COMPLETE, refresh_mode DEMAND,
--    compile_state VALID.
--    staleness = UNKNOWN: voor deze materialized view kan Oracle niet
--    bijhouden of ze verouderd is (zie ook deel 6b). Je kan dus niet op
--    deze kolom vertrouwen om te weten of je moet verversen.
-- ---------------------------------------------------------------------
SELECT mview_name, refresh_method, refresh_mode, build_mode,
       TO_CHAR(last_refresh_date, 'DD/MM HH24:MI') AS laatst_ververst,
       staleness, compile_state
FROM   user_mviews;

-- ---------------------------------------------------------------------
-- 1. Kan een FAST refresh (enkel de wijzigingen bijwerken)?
--    DBMS_MVIEW.EXPLAIN_MVIEW zegt per manier van verversen of het kan
--    (T = ja, F = nee) en waarom niet.
--    Resultaat: REFRESH_COMPLETE = T, alle REFRESH_FAST_... = F.
--    De reden die Oracle geeft is vaag ("has escaped analysis"); de
--    documentatie is duidelijker: fast refresh kan niet met CONNECT BY
--    en niet met NOT EXISTS (Data Warehousing Guide, General Restrictions
--    on Fast Refresh). Onze query bevat beide, en ook UNION.
-- ---------------------------------------------------------------------
DECLARE
  v_msg SYS.ExplainMVArrayType;
BEGIN
  DBMS_MVIEW.EXPLAIN_MVIEW('MV_ACTIEVE_DIENST', v_msg);
  FOR i IN 1 .. v_msg.COUNT LOOP
    IF v_msg(i).capability_name LIKE 'REFRESH%' THEN
      DBMS_OUTPUT.PUT_LINE(RPAD(v_msg(i).capability_name, 28) || v_msg(i).possible
                           || '  ' || v_msg(i).msgtxt);
    END IF;
  END LOOP;
END;
/

-- ---------------------------------------------------------------------
-- De oude situatie nabootsen (tijdelijk)
--   v_actieve_dienst_oud = dezelfde query als mv_actieve_dienst, maar als
--                          gewone view (rekent alles opnieuw uit bij
--                          elke vraag)
--   v_vertrekken_oud     = v_vertrekken zoals vroeger, op die oude view
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_actieve_dienst_oud AS
WITH periode AS (
  SELECT MIN(startdatum) AS eerste, MAX(einddatum) AS laatste
  FROM   dienstregeling
),
dagen AS (
  SELECT eerste + LEVEL - 1 AS datum
  FROM   periode
  CONNECT BY LEVEL <= laatste - eerste + 1
)
SELECT d.datum, dr.service_id
FROM   dagen d
JOIN   dienstregeling dr     ON d.datum BETWEEN dr.startdatum AND dr.einddatum
JOIN   dienstregeling_dag dd ON dd.service_id = dr.service_id
                            AND dd.weekdag    = d.datum - TRUNC(d.datum, 'IW')
WHERE  NOT EXISTS (SELECT 1
                   FROM   dienstregeling_uitzondering u
                   WHERE  u.service_id = dr.service_id
                   AND    u.datum = d.datum
                   AND    u.uitzonderingstype = 2)
UNION
SELECT u.datum, u.service_id
FROM   dienstregeling_uitzondering u
WHERE  u.uitzonderingstype = 1;

CREATE OR REPLACE VIEW v_vertrekken_oud AS
SELECT a.datum AS dienstdag, d.halte_id, d.vertrek_sec,
       l.korte_naam AS lijn, vt.naam AS vervoerstype, r.bestemming,
       COALESCE(h.naam_nl, h.naam_fr) AS halte_naam_nl
FROM   doortocht d
JOIN   rit r                  ON r.rit_id     = d.rit_id
JOIN   lijn l                 ON l.lijn_id    = r.lijn_id
JOIN   vervoerstype vt        ON vt.type_id   = l.type_id
JOIN   halte h                ON h.halte_id   = d.halte_id
JOIN   v_actieve_dienst_oud a ON a.service_id = r.service_id
WHERE  EXISTS (SELECT 1 FROM doortocht d2
               WHERE d2.rit_id = d.rit_id AND d2.volgnummer > d.volgnummer);

-- ---------------------------------------------------------------------
-- 2. Hetzelfde resultaat?
--    a. Alle (datum, dienst)-paren: wat in het ene zit en niet in het
--       andere. Verwacht: 0 en 0, en twee keer hetzelfde totaal.
-- ---------------------------------------------------------------------
SELECT (SELECT COUNT(*) FROM (SELECT datum, service_id FROM v_actieve_dienst_oud
                              MINUS
                              SELECT datum, service_id FROM mv_actieve_dienst)) AS enkel_in_oud,
       (SELECT COUNT(*) FROM (SELECT datum, service_id FROM mv_actieve_dienst
                              MINUS
                              SELECT datum, service_id FROM v_actieve_dienst_oud)) AS enkel_in_mv,
       (SELECT COUNT(*) FROM v_actieve_dienst_oud) AS totaal_oud,
       (SELECT COUNT(*) FROM mv_actieve_dienst)    AS totaal_mv
FROM   dual;

--    b. De vertrekken aan Montgomery op 18/03 vanaf 8:00.
--       Verwacht: twee keer hetzelfde aantal.
SELECT (SELECT COUNT(*) FROM v_vertrekken_oud
        WHERE dienstdag = DATE '2026-03-18' AND halte_id = '0089' AND vertrek_sec >= 8 * 3600) AS oud,
       (SELECT COUNT(*) FROM v_vertrekken
        WHERE dienstdag = DATE '2026-03-18' AND halte_id = '0089' AND vertrek_sec >= 8 * 3600) AS nieuw
FROM   dual;

-- ---------------------------------------------------------------------
-- 3. De schatting: hoeveel diensten rijden er op 18/03?
--    Eerst het echte aantal (75), dan wat Oracle denkt (kolom Rows in
--    het plan).
--    Vroeger (met de DECODE): gewone view 3 of 13, materialized view 76.
--    Nu: noteer zelf wat de gewone view schat. Komt dat dicht bij 75,
--    dan heeft de join de schatting verbeterd.
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS echt_aantal_diensten
FROM   mv_actieve_dienst
WHERE  datum = DATE '2026-03-18';

EXPLAIN PLAN FOR
SELECT service_id FROM v_actieve_dienst_oud WHERE datum = DATE '2026-03-18';
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXPLAIN PLAN FOR
SELECT service_id FROM mv_actieve_dienst WHERE datum = DATE '2026-03-18';
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

-- ---------------------------------------------------------------------
-- 4. Het plan van de kernquery (Montgomery, 18/03, vanaf 8:00)
--    A. gewone view. Vroeger (met de DECODE) wisselde dit: eerst
--       IDX_RIT_SERVICE en geen kernindex, na een herinstallatie wel de
--       kernindex maar sorteren (geen STOPKEY), kost 580.
--       Nu: kijk of de kernindex en STOPKEY gebruikt worden.
--    B. materialized view: verwacht INDEX RANGE SCAN op
--       IDX_DOORTOCHT_HALTE_VERTREK, en MV_ACTIEVE_DIENST via zijn index
--       of een kleine full scan.
--    Let op: EXPLAIN PLAN is een voorspelling. Vroeger schakelde Oracle
--    bij A tijdens het uitvoeren om (adaptief plan), daarom meten we ook
--    de echte tijd in deel 5.
-- ---------------------------------------------------------------------
EXPLAIN PLAN FOR
SELECT vertrek_sec, lijn, bestemming
FROM   v_vertrekken_oud
WHERE  dienstdag = DATE '2026-03-18' AND halte_id = '0089' AND vertrek_sec >= 8 * 3600
ORDER  BY vertrek_sec
FETCH FIRST 10 ROWS ONLY;
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

EXPLAIN PLAN FOR
SELECT vertrek_sec, lijn, bestemming
FROM   v_vertrekken
WHERE  dienstdag = DATE '2026-03-18' AND halte_id = '0089' AND vertrek_sec >= 8 * 3600
ORDER  BY vertrek_sec
FETCH FIRST 10 ROWS ONLY;
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

-- ---------------------------------------------------------------------
-- 5. De echte tijd
--    Zelfde aanpak als test 04: de vraag voor 50 haltes, twee rondes,
--    enkel de tweede ronde telt (dan zit alles in het geheugen).
--    p_manier begint met A (oud) of B (nieuw).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE meet_vertrekken_mv (p_manier IN VARCHAR2) IS
  v_start PLS_INTEGER;
  v_rijen PLS_INTEGER;
BEGIN
  FOR ronde IN 1 .. 2 LOOP
    v_rijen := 0;
    v_start := DBMS_UTILITY.GET_TIME;

    FOR h IN (SELECT halte_id FROM halte
              WHERE  locatietype = 0
              ORDER  BY halte_id
              FETCH FIRST 50 ROWS ONLY) LOOP
      IF p_manier LIKE 'A%' THEN
        FOR r IN (SELECT vertrek_sec, lijn, bestemming
                  FROM   v_vertrekken_oud
                  WHERE  dienstdag = DATE '2026-03-18' AND halte_id = h.halte_id
                  AND    vertrek_sec >= 8 * 3600
                  ORDER  BY vertrek_sec
                  FETCH FIRST 10 ROWS ONLY) LOOP
          v_rijen := v_rijen + 1;
        END LOOP;
      ELSE
        FOR r IN (SELECT vertrek_sec, lijn, bestemming
                  FROM   v_vertrekken
                  WHERE  dienstdag = DATE '2026-03-18' AND halte_id = h.halte_id
                  AND    vertrek_sec >= 8 * 3600
                  ORDER  BY vertrek_sec
                  FETCH FIRST 10 ROWS ONLY) LOOP
          v_rijen := v_rijen + 1;
        END LOOP;
      END IF;
    END LOOP;

    IF ronde = 2 THEN
      DBMS_OUTPUT.PUT_LINE(p_manier || ': '
        || TO_CHAR((DBMS_UTILITY.GET_TIME - v_start) / 100, 'FM9990.00')
        || ' s voor 50 haltes (' || v_rijen || ' rijen)');
    END IF;
  END LOOP;
END;
/

EXEC meet_vertrekken_mv('A. Oud (gewone view)        ')
EXEC meet_vertrekken_mv('B. Nieuw (materialized view)')

-- ---------------------------------------------------------------------
-- 6a. De prijs: opslag
--     De materialized view is een echte tabel met een index.
-- ---------------------------------------------------------------------
SELECT segment_name, segment_type, ROUND(bytes / 1024) AS kb
FROM   user_segments
WHERE  segment_name IN ('MV_ACTIEVE_DIENST', 'UK_MV_ACTIEVE_DIENST')
ORDER  BY segment_name;

-- ---------------------------------------------------------------------
-- 6b. De prijs: vergeten verversen
--     We schrappen even één dienst op 18/03 (een uitzondering van type 2)
--     en kijken wat de oude view (rekent altijd opnieuw) en de
--     materialized view (bewaard resultaat) tonen:
--       * na de wijziging, nog niet ververst: de MV toont nog 75 = verouderd
--       * na DBMS_MVIEW.REFRESH: ook de MV toont 74
--     Daarna zetten we alles terug.
--     De staleness blijft de hele tijd UNKNOWN: Oracle waarschuwt je dus
--     niet dat de MV verouderd is.
--     Let op: REFRESH doet zelf een COMMIT, dus de wijziging moet echt
--     gecommit worden. Loopt er iets mis, dan ruimt het EXCEPTION-deel op.
-- ---------------------------------------------------------------------
DECLARE
  v_service dienstregeling.service_id%TYPE;
  v_start   PLS_INTEGER;

  PROCEDURE toon (p_moment IN VARCHAR2) IS
    v_oud   PLS_INTEGER;
    v_mv    PLS_INTEGER;
    v_stale user_mviews.staleness%TYPE;
  BEGIN
    SELECT COUNT(*) INTO v_oud FROM v_actieve_dienst_oud WHERE datum = DATE '2026-03-18';
    SELECT COUNT(*) INTO v_mv  FROM mv_actieve_dienst    WHERE datum = DATE '2026-03-18';
    SELECT staleness INTO v_stale FROM user_mviews WHERE mview_name = 'MV_ACTIEVE_DIENST';
    DBMS_OUTPUT.PUT_LINE(RPAD(p_moment, 34) || 'oude view: ' || v_oud
                         || '   materialized view: ' || v_mv || '   (' || v_stale || ')');
  END;
BEGIN
  -- een dienst die op 18/03 rijdt en daar nog geen uitzondering heeft
  SELECT MIN(a.service_id) INTO v_service
  FROM   mv_actieve_dienst a
  WHERE  a.datum = DATE '2026-03-18'
  AND    NOT EXISTS (SELECT 1 FROM dienstregeling_uitzondering u
                     WHERE u.service_id = a.service_id AND u.datum = a.datum);

  toon('Startpunt');

  INSERT INTO dienstregeling_uitzondering (service_id, datum, uitzonderingstype)
  VALUES (v_service, DATE '2026-03-18', 2);
  COMMIT;
  toon('Dienst geschrapt, niet ververst');

  v_start := DBMS_UTILITY.GET_TIME;
  DBMS_MVIEW.REFRESH('MV_ACTIEVE_DIENST', method => 'C');
  DBMS_OUTPUT.PUT_LINE('(verversen duurde '
    || TO_CHAR((DBMS_UTILITY.GET_TIME - v_start) / 100, 'FM9990.00') || ' s)');
  toon('Na verversen');

  -- terugzetten
  DELETE FROM dienstregeling_uitzondering
  WHERE  service_id = v_service AND datum = DATE '2026-03-18';
  COMMIT;
  DBMS_MVIEW.REFRESH('MV_ACTIEVE_DIENST', method => 'C');
  toon('Teruggezet en ververst');
EXCEPTION
  WHEN OTHERS THEN
    ROLLBACK;
    DELETE FROM dienstregeling_uitzondering
    WHERE  service_id = v_service AND datum = DATE '2026-03-18' AND uitzonderingstype = 2;
    COMMIT;
    DBMS_MVIEW.REFRESH('MV_ACTIEVE_DIENST', method => 'C');
    RAISE;
END;
/

-- ---------------------------------------------------------------------
-- Opruimen: de tijdelijke views en de meetprocedure
-- Statistieken opnieuw, want de MV is net twee keer ververst.
-- ---------------------------------------------------------------------
DROP PROCEDURE meet_vertrekken_mv;
DROP VIEW v_vertrekken_oud;
DROP VIEW v_actieve_dienst_oud;

EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'MV_ACTIEVE_DIENST');
