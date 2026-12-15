-- =====================================================================
-- 04_transformatie.sql
-- Uitvoeren als: MIVB, na 01, 02 en load\laden.ps1, als script (F5)
-- Duurt:         ongeveer een minuut (vooral de 1,5 miljoen doortochten)
--
-- Wat:    zet de ruwe tekst uit staging om naar de modeltabellen:
--           tijden 'HH:MM:SS'  -> seconden sinds middernacht
--           datums 'YYYYMMDD'  -> DATE
--           weekdagen 1 / 0    -> een rij per dag in dienstregeling_dag
--           vertalingen        -> naam_fr en naam_nl
-- Let op: maakt de tabellen eerst leeg, ook favorieten en storingen.
--         Draai daarna altijd 05 opnieuw (verse indexen).
--         Kom je van 02, draai dan ook 06 (de materialized view).
-- =====================================================================

-- Decimaalteken: GTFS schrijft 50.838006 met een punt, Belgische
-- instellingen verwachten een komma. '.,' = punt voor decimalen, komma
-- voor duizendtallen, enkel voor deze sessie.
ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,';

-- ---------------------------------------------------------------------
-- 0. Alles leegmaken: eerst de kinderen, dan de ouders (anders weigert
--    een foreign key)
--    * TRUNCATE op doortocht: veel sneller dan DELETE. Mag omdat geen
--      tabel naar doortocht verwijst.
--    * station_id eerst leegmaken: haltes verwijzen naar elkaar.
-- ---------------------------------------------------------------------
TRUNCATE TABLE doortocht;
DELETE FROM favoriete_halte;
DELETE FROM storing;
DELETE FROM rit;
DELETE FROM dienstregeling_uitzondering;
DELETE FROM dienstregeling_dag;
DELETE FROM dienstregeling;
UPDATE halte SET station_id = NULL;
DELETE FROM halte;
DELETE FROM lijn;
DELETE FROM vervoerstype;
COMMIT;

-- ---------------------------------------------------------------------
-- 1. Vervoerstype
--    SELECT DISTINCT: elk type maar één keer.
--    CASE geeft de code een naam: 0 = Tram, 1 = Metro, 3 = Bus.
-- ---------------------------------------------------------------------
INSERT INTO vervoerstype (type_id, naam)
SELECT DISTINCT
       TO_NUMBER(route_type),
       CASE TO_NUMBER(route_type)
         WHEN 0 THEN 'Tram'
         WHEN 1 THEN 'Metro'
         WHEN 3 THEN 'Bus'
         ELSE 'Type ' || route_type
       END
FROM   stg_routes;

-- ---------------------------------------------------------------------
-- 2. Lijn, met de Franse en Nederlandse naam
--    Een vertaling hangt aan de tekst zelf: we zoeken op de originele
--    naam (t.field_value = r.route_long_name).
--    * (SELECT MAX(...) ...): een subquery per taal, "zoek de vertaling
--      van deze naam". Geen vertaling = NULL, de lijn komt toch mee.
--    * MAX: hoogstens één waarde, ook als er ooit twee vertalingen zijn.
--    * COALESCE(a, b): geeft a, of b als a leeg is. Geen Franse
--      vertaling? Dan de originele naam.
-- ---------------------------------------------------------------------
INSERT INTO lijn (lijn_id, korte_naam, lange_naam_fr, lange_naam_nl,
                  type_id, kleur, tekstkleur)
SELECT r.route_id,
       r.route_short_name,
       COALESCE((SELECT MAX(t.translation) FROM stg_translations t
                 WHERE  t.table_name = 'routes' AND t.language = 'fr'
                 AND    t.field_value = r.route_long_name),
                r.route_long_name),
       (SELECT MAX(t.translation) FROM stg_translations t
        WHERE  t.table_name = 'routes' AND t.language = 'nl'
        AND    t.field_value = r.route_long_name),
       TO_NUMBER(r.route_type),
       r.route_color,
       r.route_text_color
FROM   stg_routes r;

-- ---------------------------------------------------------------------
-- 3. Dienstregeling, weekdagen en uitzonderingen
-- ---------------------------------------------------------------------

-- 3a. De periode. TO_DATE('20260316', 'YYYYMMDD') maakt er een datum van.
INSERT INTO dienstregeling (service_id, startdatum, einddatum)
SELECT service_id,
       TO_DATE(start_date, 'YYYYMMDD'),
       TO_DATE(end_date,   'YYYYMMDD')
FROM   stg_calendar;

-- 3b. De weekdagen. Elke regel neemt de diensten met een 1 voor die dag
--     en geeft ze het nummer van de dag (0 = maandag ... 6 = zondag).
--     UNION ALL plakt de 7 resultaten onder elkaar.
INSERT INTO dienstregeling_dag (service_id, weekdag)
SELECT service_id, 0 FROM stg_calendar WHERE TO_NUMBER(monday)    = 1 UNION ALL
SELECT service_id, 1 FROM stg_calendar WHERE TO_NUMBER(tuesday)   = 1 UNION ALL
SELECT service_id, 2 FROM stg_calendar WHERE TO_NUMBER(wednesday) = 1 UNION ALL
SELECT service_id, 3 FROM stg_calendar WHERE TO_NUMBER(thursday)  = 1 UNION ALL
SELECT service_id, 4 FROM stg_calendar WHERE TO_NUMBER(friday)    = 1 UNION ALL
SELECT service_id, 5 FROM stg_calendar WHERE TO_NUMBER(saturday)  = 1 UNION ALL
SELECT service_id, 6 FROM stg_calendar WHERE TO_NUMBER(sunday)    = 1;

-- 3c. De uitzonderingen: type 1 = extra dag, 2 = geschrapte dag.
INSERT INTO dienstregeling_uitzondering (service_id, datum, uitzonderingstype)
SELECT service_id,
       TO_DATE(datum, 'YYYYMMDD'),
       TO_NUMBER(exception_type)
FROM   stg_calendar_dates;

-- ---------------------------------------------------------------------
-- 4. Halte, in twee stappen
--    Een perron verwijst naar zijn station, en dat station moet dan al
--    bestaan. Daarom eerst alle haltes, daarna pas station_id.
-- ---------------------------------------------------------------------

-- 4a. Alle haltes, zonder station. Namen zoals bij de lijnen (deel 2).
--     NVL(x, 0): is locatietype leeg, gebruik dan 0.
INSERT INTO halte (halte_id, naam_fr, naam_nl, breedtegraad, lengtegraad, locatietype)
SELECT s.stop_id,
       COALESCE((SELECT MAX(t.translation) FROM stg_translations t
                 WHERE  t.table_name = 'stops' AND t.language = 'fr'
                 AND    t.field_value = s.stop_name),
                s.stop_name),
       (SELECT MAX(t.translation) FROM stg_translations t
        WHERE  t.table_name = 'stops' AND t.language = 'nl'
        AND    t.field_value = s.stop_name),
       TO_NUMBER(s.stop_lat),
       TO_NUMBER(s.stop_lon),
       NVL(TO_NUMBER(s.location_type), 0)
FROM   stg_stops s;

-- 4b. Het station invullen bij de haltes die er een hebben.
--     SET ... = (SELECT ...): haal het parent_station van deze halte op.
--     WHERE EXISTS: enkel haltes die echt een station hebben.
UPDATE halte h
SET    h.station_id = (SELECT s.parent_station
                       FROM   stg_stops s
                       WHERE  s.stop_id = h.halte_id)
WHERE  EXISTS (SELECT 1 FROM stg_stops s
               WHERE  s.stop_id = h.halte_id AND s.parent_station IS NOT NULL);

-- ---------------------------------------------------------------------
-- 5. Rit: gewoon kopiëren, enkel de richting wordt een getal
-- ---------------------------------------------------------------------
INSERT INTO rit (rit_id, lijn_id, service_id, bestemming, richting)
SELECT trip_id, route_id, service_id, trip_headsign, TO_NUMBER(direction_id)
FROM   stg_trips;

-- ---------------------------------------------------------------------
-- 6. Doortocht: tijden omrekenen naar seconden
--    uren x 3600 + minuten x 60 + seconden ('27:58:00' -> 100680)
--    * Binnenste SELECT: LPAD(tijd, 8, '0') vult links aan met nullen tot
--      8 tekens ('4:26:00' -> '04:26:00'). Zo staan uur, minuten en
--      seconden altijd op dezelfde plaats.
--    * Buitenste SELECT: SUBSTR(tekst, vanaf, aantal) knipt ze eruit:
--      positie 1-2 = uur, 4-5 = minuten, 7-8 = seconden.
-- ---------------------------------------------------------------------
INSERT INTO doortocht (rit_id, volgnummer, halte_id, aankomst_sec, vertrek_sec)
SELECT trip_id,
       TO_NUMBER(stop_sequence),
       stop_id,
       TO_NUMBER(SUBSTR(aankomst, 1, 2)) * 3600
     + TO_NUMBER(SUBSTR(aankomst, 4, 2)) * 60
     + TO_NUMBER(SUBSTR(aankomst, 7, 2)),
       TO_NUMBER(SUBSTR(vertrek, 1, 2)) * 3600
     + TO_NUMBER(SUBSTR(vertrek, 4, 2)) * 60
     + TO_NUMBER(SUBSTR(vertrek, 7, 2))
FROM  (SELECT trip_id, stop_sequence, stop_id,
              LPAD(arrival_time,   8, '0') AS aankomst,
              LPAD(departure_time, 8, '0') AS vertrek
       FROM   stg_stop_times);

COMMIT;

-- ---------------------------------------------------------------------
-- 7. Afwerking
-- ---------------------------------------------------------------------

-- 7a. De primaire sleutel van doortocht compact maken
--     Tijdens het inladen groeit die index rij per rij en raakt hij half
--     leeg (gemeten: 104 MB, na REBUILD 56 MB). De andere indexen maakt 05.
ALTER INDEX pk_doortocht REBUILD;

-- 7b. De materialized view verversen (zie 06): na een import klopt ze
--     niet meer. 'C' = complete: alles opnieuw uitrekenen.
--     Na 02 bestaat ze nog niet: ORA-23401. Normaal, het script loopt verder.
EXEC DBMS_MVIEW.REFRESH('MV_ACTIEVE_DIENST', 'C');

-- 7c. Statistieken verzamelen
--     Oracle telt de rijen en bekijkt hoe de waarden verdeeld zijn. Daarmee
--     kiest hij hoe hij een query uitvoert. Zonder statistieken kiest hij slecht.
EXEC DBMS_STATS.GATHER_SCHEMA_STATS(USER);
