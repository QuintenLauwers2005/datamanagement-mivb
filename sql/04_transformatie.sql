-- =====================================================================
-- 04_transformatie.sql
-- Uit te voeren als MIVB, NA 01, 02 en load\laden.ps1, als script (F5)
--
-- Dit is de opkuisstap. We halen de ruwe tekst uit de staging-tabellen
-- en zetten die om naar de nette modeltabellen:
--   * tijden 'HH:MM:SS' -> seconden sinds middernacht
--   * datums 'YYYYMMDD' -> echte datums
--   * weekdagen 1 / 0   -> een rij per dag in dienstregeling_dag
--   * vertalingen       -> naam_fr en naam_nl
--
-- Je kan het script opnieuw draaien: het maakt de tabellen eerst leeg.
-- Let op: daarbij verdwijnen ook favorieten en storingen, want die
-- verwijzen naar haltes en lijnen.
-- Duurt ongeveer een minuut (vooral door de 1,5 miljoen doortochten).
--
-- Daarna altijd 05 opnieuw draaien: dat maakt de indexen vers aan.
-- Kom je van 02, draai dan ook 06: dat maakt de materialized view.
-- =====================================================================

-- Decimaalteken instellen
-- Coördinaten staan in GTFS met een punt (50.838006). Met Belgische
-- instellingen verwacht Oracle een komma. Hiermee zeggen we: voor deze
-- sessie is de punt het decimaalteken.
ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,';

-- ---------------------------------------------------------------------
-- 0. Alles leegmaken
--    Eerst de tabellen die naar andere verwijzen, dan de rest. Anders
--    klaagt een foreign key.
--    * doortocht met TRUNCATE: veel sneller dan DELETE. Kan hier omdat
--      geen enkele tabel naar doortocht verwijst.
--    * Bij halte eerst station_id leegmaken, want haltes verwijzen naar
--      elkaar (perron -> station).
--    * Het wissen van favorieten laat de teller-trigger (script 07) wel
--      lopen: die zet halte.aantal_favorieten terug op 0. Geen probleem,
--      de haltes worden meteen daarna toch gewist.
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
--    Neemt de types die echt voorkomen en geeft ze een naam:
--    0 = Tram, 1 = Metro, 3 = Bus.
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
-- 2. Lijn
--    Kopieert de lijnen en zoekt er de Franse en Nederlandse naam bij.
--    Speciaal aan GTFS: een vertaling hangt aan de tekst zelf, niet aan
--    een id. Dus zoeken we op de originele naam (field_value).
--    * Per taal een kleine subquery: "zoek de vertaling van deze naam".
--      Is er geen, dan geeft ze NULL en komt de lijn toch mee.
--    * MAX: mocht een naam toch twee vertalingen hebben, dan nemen we er
--      één. Zo krijg je nooit een fout of een dubbele lijn.
--    * COALESCE: geen Franse vertaling? Dan de originele naam.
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
--    a. De periode: '20260316' wordt een echte datum.
--    b. De weekdagen: GTFS geeft 7 kolommen (monday ... sunday) met 1 of 0.
--       Voor elke 1 maken we een rij in dienstregeling_dag, met het nummer
--       van die dag (0 = maandag ... 6 = zondag).
--       UNION ALL plakt de 7 resultaten gewoon onder elkaar.
--    c. De uitzonderingen: datum en type (1 = extra, 2 = geschrapt).
-- ---------------------------------------------------------------------
INSERT INTO dienstregeling (service_id, startdatum, einddatum)
SELECT service_id,
       TO_DATE(start_date, 'YYYYMMDD'),
       TO_DATE(end_date,   'YYYYMMDD')
FROM   stg_calendar;

INSERT INTO dienstregeling_dag (service_id, weekdag)
SELECT service_id, 0 FROM stg_calendar WHERE TO_NUMBER(monday)    = 1 UNION ALL
SELECT service_id, 1 FROM stg_calendar WHERE TO_NUMBER(tuesday)   = 1 UNION ALL
SELECT service_id, 2 FROM stg_calendar WHERE TO_NUMBER(wednesday) = 1 UNION ALL
SELECT service_id, 3 FROM stg_calendar WHERE TO_NUMBER(thursday)  = 1 UNION ALL
SELECT service_id, 4 FROM stg_calendar WHERE TO_NUMBER(friday)    = 1 UNION ALL
SELECT service_id, 5 FROM stg_calendar WHERE TO_NUMBER(saturday)  = 1 UNION ALL
SELECT service_id, 6 FROM stg_calendar WHERE TO_NUMBER(sunday)    = 1;

INSERT INTO dienstregeling_uitzondering (service_id, datum, uitzonderingstype)
SELECT service_id,
       TO_DATE(datum, 'YYYYMMDD'),
       TO_NUMBER(exception_type)
FROM   stg_calendar_dates;

-- ---------------------------------------------------------------------
-- 4. Halte, in twee stappen
--    Een perron verwijst naar zijn station, maar dat station moet dan al
--    bestaan. Daarom:
--    a. eerst alle haltes toevoegen, zonder station_id
--       (FR/NL-naam op dezelfde manier als bij de lijnen; leeg locatietype = 0)
--    b. daarna station_id invullen
--    Zo maakt de volgorde van de rijen niet uit.
-- ---------------------------------------------------------------------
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

UPDATE halte h
SET    h.station_id = (SELECT s.parent_station
                       FROM   stg_stops s
                       WHERE  s.stop_id = h.halte_id)
WHERE  EXISTS (SELECT 1 FROM stg_stops s
               WHERE  s.stop_id = h.halte_id AND s.parent_station IS NOT NULL);

-- ---------------------------------------------------------------------
-- 5. Rit
--    Gewoon kopiëren, enkel de richting wordt een getal.
-- ---------------------------------------------------------------------
INSERT INTO rit (rit_id, lijn_id, service_id, bestemming, richting)
SELECT trip_id, route_id, service_id, trip_headsign, TO_NUMBER(direction_id)
FROM   stg_trips;

-- ---------------------------------------------------------------------
-- 6. Doortocht: tijden omrekenen naar seconden
--    uren x 3600 + minuten x 60 + seconden
--    Voorbeeld: '27:58:00' -> 27*3600 + 58*60 + 0 = 100680
--    * De binnenste SELECT zet er eerst een 0 voor als het uur maar één
--      cijfer heeft ('4:26:00' -> '04:26:00'). Dan staan uur, minuten en
--      seconden altijd op dezelfde plaats.
--    * De buitenste SELECT knipt ze eruit met SUBSTR (vanaf positie, aantal
--      tekens) en rekent.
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
-- 6b. De primaire sleutel van doortocht opnieuw opbouwen
--     Tijdens het inladen groeit die index rij per rij en wordt hij half
--     leeg en rommelig. Een REBUILD maakt hem weer compact.
--     Gemeten: pk_doortocht ging van 104 MB naar 56 MB.
--     De andere indexen maakt 05 daarna vers aan, die zijn al compact.
-- ---------------------------------------------------------------------
ALTER INDEX pk_doortocht REBUILD;

-- ---------------------------------------------------------------------
-- 6c. De materialized view mv_actieve_dienst verversen
--     Die bewaart welke diensten op welke dag rijden (zie 06_views.sql).
--     Na een nieuwe import klopt dat niet meer, dus rekenen we ze hier
--     opnieuw uit ('C' = complete: alles opnieuw).
--     Vergeet je dit, dan toont de app de diensten van de vorige import.
--     Na 02 bestaat ze nog niet (06 maakt ze pas). Dan geeft deze regel
--     een foutmelding (ORA-23401). Dat is normaal: het script loopt verder.
-- ---------------------------------------------------------------------
EXEC DBMS_MVIEW.REFRESH('MV_ACTIEVE_DIENST', 'C');

-- ---------------------------------------------------------------------
-- 7. Statistieken verzamelen
--    (ook voor mv_actieve_dienst, die net ververst is)
--    Oracle telt hoeveel rijen elke tabel heeft en hoe de waarden
--    verdeeld zijn. Daarmee beslist hij hoe hij een query het snelst
--    uitvoert. Zonder die info maakt hij slechte keuzes, en kloppen de
--    metingen in de indextests niet.
-- ---------------------------------------------------------------------
EXEC DBMS_STATS.GATHER_SCHEMA_STATS(USER);
