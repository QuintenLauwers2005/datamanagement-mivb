-- =====================================================================
-- 01_controle_staging.sql
-- Uit te voeren als MIVB na load\laden.ps1, als script (F5)
--
-- Hier kijken we of het inladen goed gelukt is, en we bekijken de ruwe
-- data eens van dichtbij. Wat we hier vinden, bepaalt een paar keuzes in
-- het datamodel (lengtes van kolommen, tekst of getal, ...).
-- =====================================================================

-- 1. Hoeveel rijen zitten er in elke tabel?
--    Controle: stg_stop_times moet 1.559.649 rijen hebben
--    (het bestand heeft 1.559.650 regels, min de kopregel).
SELECT 'stg_routes'         AS tabel, COUNT(*) AS aantal FROM stg_routes         UNION ALL
SELECT 'stg_stops',                   COUNT(*)           FROM stg_stops          UNION ALL
SELECT 'stg_calendar',                COUNT(*)           FROM stg_calendar       UNION ALL
SELECT 'stg_calendar_dates',          COUNT(*)           FROM stg_calendar_dates UNION ALL
SELECT 'stg_trips',                   COUNT(*)           FROM stg_trips          UNION ALL
SELECT 'stg_translations',            COUNT(*)           FROM stg_translations   UNION ALL
SELECT 'stg_stop_times',              COUNT(*)           FROM stg_stop_times;

-- 2. Hoe lang zijn de codes en namen maximaal?
--    Daarop baseren we de lengtes van de VARCHAR2-kolommen in het model.
SELECT MAX(LENGTH(route_id))   AS max_route_id,
       MAX(LENGTH(service_id)) AS max_service_id,
       MAX(LENGTH(trip_id))    AS max_trip_id
FROM   stg_trips;

SELECT MAX(LENGTH(stop_id))    AS max_stop_id,
       MAX(LENGTH(stop_name))  AS max_stop_name
FROM   stg_stops;

-- 3. Hoeveel haltes heeft de langste rit?
--    In het model is volgnummer een NUMBER(3), dus dit moet onder 1000 blijven.
SELECT MAX(TO_NUMBER(stop_sequence)) AS max_volgnummer FROM stg_stop_times;

-- 4. Hoeveel vertrekken zijn er na middernacht (24:00:00 of later)?
--    Dit toont waarom we tijden als seconden opslaan en niet als DATE.
--    LPAD zet er een 0 voor bij tijden zoals 4:26:00, anders klopt de
--    vergelijking niet.
SELECT COUNT(*)            AS aantal_na_middernacht,
       MAX(departure_time) AS laatste_vertrek
FROM   stg_stop_times
WHERE  LPAD(departure_time, 8, '0') >= '24:00:00';

-- 5. Staan er diensten in calendar_dates die niet in calendar staan?
--    Verwacht: 0. Anders mislukt script 04 op de foreign key van
--    dienstregeling_uitzondering.
SELECT COUNT(DISTINCT cd.service_id) AS enkel_in_calendar_dates
FROM   stg_calendar_dates cd
WHERE  NOT EXISTS (SELECT 1 FROM stg_calendar c WHERE c.service_id = cd.service_id);

-- 6. Verwijzen perrons naar een station dat niet bestaat?
--    Verwacht: 0. Anders mislukt de foreign key halte -> station.
SELECT COUNT(*) AS ontbrekende_stations
FROM   stg_stops s
WHERE  s.parent_station IS NOT NULL
AND    NOT EXISTS (SELECT 1 FROM stg_stops p WHERE p.stop_id = s.parent_station);

-- 7. Verwijzen doortochten naar een rit of halte die niet bestaat?
--    Verwacht: twee keer 0. Anders mislukken de foreign keys van doortocht.
SELECT
  (SELECT COUNT(*) FROM stg_stop_times st
   WHERE NOT EXISTS (SELECT 1 FROM stg_trips t WHERE t.trip_id = st.trip_id)) AS trips_ontbreken,
  (SELECT COUNT(*) FROM stg_stop_times st
   WHERE NOT EXISTS (SELECT 1 FROM stg_stops s WHERE s.stop_id = st.stop_id)) AS stops_ontbreken
FROM dual;

-- 8. Hoeveel halte-codes beginnen met een 0?
--    Als dat er zijn, bewijst het waarom halte_id tekst moet zijn: als
--    getal zou die 0 verdwijnen (0089 -> 89).
SELECT COUNT(*) AS haltes_met_voorloopnul FROM stg_stops WHERE stop_id LIKE '0%';

-- 9. Welke vertalingen zitten er in translations?
--    Toont voor welke tabellen en velden er een FR- en NL-versie is.
SELECT table_name, field_name, language, COUNT(*) AS aantal
FROM   stg_translations
GROUP  BY table_name, field_name, language
ORDER  BY table_name, field_name, language;
