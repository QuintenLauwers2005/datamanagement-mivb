-- =====================================================================
-- 04_transformatie.sql
-- Uit te voeren als MIVB, NA 01-03 en load\laden.ps1, als script (F5)
--
-- Dit is de opkuisstap. We halen de ruwe tekst uit de staging-tabellen
-- en zetten die om naar de nette modeltabellen:
--   * tijden 'HH:MM:SS' -> seconden sinds middernacht
--   * datums 'YYYYMMDD' -> echte datums
--   * '0' / '1'         -> getallen
--   * vertalingen       -> naam_fr en naam_nl
--
-- Je kan het script opnieuw draaien: het maakt de tabellen eerst leeg.
-- Let op: daarbij verdwijne§n ook favorieten en storingen, want die
-- verwijzen naar haltes en lijnen.
-- Duurt ongeveer een minuut (vooral door de 1,5 miljoen doortochten).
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
--    een id. Dus koppelen we op de originele naam.
--    LEFT JOIN: een lijn zonder vertaling komt toch mee (NL blijft dan leeg).
-- ---------------------------------------------------------------------
INSERT INTO lijn (lijn_id, korte_naam, lange_naam_fr, lange_naam_nl,
                  type_id, kleur, tekstkleur)
SELECT r.route_id,
       r.route_short_name,
       COALESCE(fr.translation, r.route_long_name),
       nl.translation,
       TO_NUMBER(r.route_type),
       r.route_color,
       r.route_text_color
FROM   stg_routes r
LEFT JOIN (SELECT field_value, MAX(translation) AS translation
           FROM   stg_translations
           WHERE  table_name = 'routes' AND field_name = 'route_long_name' AND language = 'fr'
           GROUP  BY field_value) fr ON fr.field_value = r.route_long_name
LEFT JOIN (SELECT field_value, MAX(translation) AS translation
           FROM   stg_translations
           WHERE  table_name = 'routes' AND field_name = 'route_long_name' AND language = 'nl'
           GROUP  BY field_value) nl ON nl.field_value = r.route_long_name;

-- ---------------------------------------------------------------------
-- 3. Dienstregeling en uitzonderingen
--    '1' / '0' wordt een getal, '20260406' wordt een echte datum.
-- ---------------------------------------------------------------------
INSERT INTO dienstregeling (service_id, maandag, dinsdag, woensdag, donderdag,
                            vrijdag, zaterdag, zondag, startdatum, einddatum)
SELECT service_id,
       TO_NUMBER(monday), TO_NUMBER(tuesday), TO_NUMBER(wednesday),
       TO_NUMBER(thursday), TO_NUMBER(friday), TO_NUMBER(saturday),
       TO_NUMBER(sunday),
       TO_DATE(start_date, 'YYYYMMDD'),
       TO_DATE(end_date,   'YYYYMMDD')
FROM   stg_calendar;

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
--       (met FR/NL-naam zoals bij de lijnen; leeg locatietype = 0)
--    b. daarna station_id invullen
--    Zo maakt de volgorde van de rijen niet uit.
-- ---------------------------------------------------------------------
INSERT INTO halte (halte_id, naam_fr, naam_nl, breedtegraad, lengtegraad, locatietype)
SELECT s.stop_id,
       COALESCE(fr.translation, s.stop_name),
       nl.translation,
       TO_NUMBER(s.stop_lat),
       TO_NUMBER(s.stop_lon),
       NVL(TO_NUMBER(s.location_type), 0)
FROM   stg_stops s
LEFT JOIN (SELECT field_value, MAX(translation) AS translation
           FROM   stg_translations
           WHERE  table_name = 'stops' AND field_name = 'stop_name' AND language = 'fr'
           GROUP  BY field_value) fr ON fr.field_value = s.stop_name
LEFT JOIN (SELECT field_value, MAX(translation) AS translation
           FROM   stg_translations
           WHERE  table_name = 'stops' AND field_name = 'stop_name' AND language = 'nl'
           GROUP  BY field_value) nl ON nl.field_value = s.stop_name;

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
--    LPAD zet er een 0 voor als het uur maar één cijfer heeft
--    ('4:26:00' -> '04:26:00'), zodat het knippen altijd klopt.
-- ---------------------------------------------------------------------
INSERT INTO doortocht (rit_id, volgnummer, halte_id, aankomst_sec, vertrek_sec)
SELECT trip_id,
       TO_NUMBER(stop_sequence),
       stop_id,
       TO_NUMBER(SUBSTR(LPAD(arrival_time, 8, '0'), 1, 2)) * 3600
     + TO_NUMBER(SUBSTR(LPAD(arrival_time, 8, '0'), 4, 2)) * 60
     + TO_NUMBER(SUBSTR(LPAD(arrival_time, 8, '0'), 7, 2)),
       TO_NUMBER(SUBSTR(LPAD(departure_time, 8, '0'), 1, 2)) * 3600
     + TO_NUMBER(SUBSTR(LPAD(departure_time, 8, '0'), 4, 2)) * 60
     + TO_NUMBER(SUBSTR(LPAD(departure_time, 8, '0'), 7, 2))
FROM   stg_stop_times;

COMMIT;

-- ---------------------------------------------------------------------
-- 6b. Indexen op doortocht opnieuw opbouwen
--     Tijdens het inladen groeien de indexen rij per rij en worden ze
--     half leeg en rommelig. Een REBUILD maakt ze weer compact.
--     Gemeten: pk_doortocht ging van 104 MB naar 56 MB.
-- ---------------------------------------------------------------------
BEGIN
  FOR i IN (SELECT index_name FROM user_indexes WHERE table_name = 'DOORTOCHT') LOOP
    EXECUTE IMMEDIATE 'ALTER INDEX ' || i.index_name || ' REBUILD';
  END LOOP;
END;
/

-- ---------------------------------------------------------------------
-- 6c. De materialized view mv_actieve_dienst verversen
--     Die bewaart welke diensten op welke dag rijden (zie 06_views.sql).
--     Na een nieuwe import klopt dat niet meer, dus rekenen we ze hier
--     opnieuw uit ('C' = complete: alles opnieuw).
--     Bij de allereerste installatie bestaat ze nog niet (06 komt na 04),
--     daarom de lus: enkel verversen als ze er is.
--     Vergeet je dit, dan toont de app de diensten van de vorige import.
-- ---------------------------------------------------------------------
BEGIN
  FOR m IN (SELECT mview_name FROM user_mviews WHERE mview_name = 'MV_ACTIEVE_DIENST') LOOP
    DBMS_MVIEW.REFRESH(m.mview_name, method => 'C');
  END LOOP;
END;
/

-- ---------------------------------------------------------------------
-- 7. Statistieken verzamelen
--    (ook voor mv_actieve_dienst, die net ververst is)
--    Oracle telt hoeveel rijen elke tabel heeft en hoe de waarden
--    verdeeld zijn. Daarmee beslist hij hoe hij een query het snelst
--    uitvoert. Zonder die info maakt hij slechte keuzes, en kloppen de
--    metingen in de indextests niet.
-- ---------------------------------------------------------------------
BEGIN
  DBMS_STATS.GATHER_SCHEMA_STATS(ownname => USER);
END;
/
