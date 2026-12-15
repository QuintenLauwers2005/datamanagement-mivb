-- =====================================================================
-- 01_controle_staging.sql
-- Uitvoeren als: MIVB, na load\laden.ps1, als script (F5)
--
-- Wat:    is het inladen gelukt, en hoe ziet de ruwe data eruit?
-- Waarom: wat we hier vinden, bepaalt keuzes in het datamodel (02):
--         lengtes van kolommen, tekst of getal, seconden in plaats van DATE.
-- =====================================================================

-- 1. Hoeveel rijen zitten er in elke tabel?
--    Verwacht: routes 86, stops 2.752, calendar 339, calendar_dates 538,
--    trips 73.322, stop_times 1.559.649 (het bestand min de kopregel).
SELECT 'stg_routes'         AS tabel, COUNT(*) AS aantal FROM stg_routes         UNION ALL
SELECT 'stg_stops',                   COUNT(*)           FROM stg_stops          UNION ALL
SELECT 'stg_calendar',                COUNT(*)           FROM stg_calendar       UNION ALL
SELECT 'stg_calendar_dates',          COUNT(*)           FROM stg_calendar_dates UNION ALL
SELECT 'stg_trips',                   COUNT(*)           FROM stg_trips          UNION ALL
SELECT 'stg_translations',            COUNT(*)           FROM stg_translations   UNION ALL
SELECT 'stg_stop_times',              COUNT(*)           FROM stg_stop_times;

-- 2. Hoe lang zijn de codes en namen maximaal? (MAX(LENGTH(...)))
--    Daarop zijn de VARCHAR2-lengtes in 02 gebaseerd.
--    Verwacht: route_id 2, service_id 9, trip_id 18, stop_id 7, stop_name 35.
SELECT MAX(LENGTH(route_id))   AS max_route_id,
       MAX(LENGTH(service_id)) AS max_service_id,
       MAX(LENGTH(trip_id))    AS max_trip_id
FROM   stg_trips;

SELECT MAX(LENGTH(stop_id))    AS max_stop_id,
       MAX(LENGTH(stop_name))  AS max_stop_name
FROM   stg_stops;

-- 3. Hoeveel haltes heeft de langste rit?
--    Verwacht: 40. volgnummer is NUMBER(3), dus onder 1000 blijven volstaat.
SELECT MAX(TO_NUMBER(stop_sequence)) AS max_volgnummer FROM stg_stop_times;

-- 4. Hoeveel vertrekken zijn er na middernacht (24:00:00 of later)?
--    Verwacht: 51.497, laatste om 27:58:00. Daarom seconden en geen DATE.
--    LPAD(tijd, 8, '0') maakt van '4:26:00' eerst '04:26:00', anders
--    vergelijkt de tekst verkeerd ('4...' > '2...').
SELECT COUNT(*)            AS aantal_na_middernacht,
       MAX(departure_time) AS laatste_vertrek
FROM   stg_stop_times
WHERE  LPAD(departure_time, 8, '0') >= '24:00:00';

-- 5. Diensten in calendar_dates die niet in calendar staan?
--    Verwacht: 0. Anders mislukt de foreign key van dienstregeling_uitzondering.
--    NOT EXISTS: hou de rijen waarvoor de subquery niets vindt.
SELECT COUNT(DISTINCT cd.service_id) AS enkel_in_calendar_dates
FROM   stg_calendar_dates cd
WHERE  NOT EXISTS (SELECT 1 FROM stg_calendar c WHERE c.service_id = cd.service_id);

-- 6. Perrons die naar een onbestaand station verwijzen?
--    Verwacht: 0. Anders mislukt de foreign key halte -> station.
SELECT COUNT(*) AS ontbrekende_stations
FROM   stg_stops s
WHERE  s.parent_station IS NOT NULL
AND    NOT EXISTS (SELECT 1 FROM stg_stops p WHERE p.stop_id = s.parent_station);

-- 7. Doortochten met een onbestaande rit of halte?
--    Verwacht: twee keer 0. Anders mislukken de foreign keys van doortocht.
SELECT
  (SELECT COUNT(*) FROM stg_stop_times st
   WHERE NOT EXISTS (SELECT 1 FROM stg_trips t WHERE t.trip_id = st.trip_id)) AS trips_ontbreken,
  (SELECT COUNT(*) FROM stg_stop_times st
   WHERE NOT EXISTS (SELECT 1 FROM stg_stops s WHERE s.stop_id = st.stop_id)) AS stops_ontbreken
FROM dual;

-- 8. Hoeveel halte-codes beginnen met een 0? (LIKE '0%')
--    Verwacht: 238. Bewijst waarom halte_id tekst is: als getal wordt 0089 -> 89.
SELECT COUNT(*) AS haltes_met_voorloopnul FROM stg_stops WHERE stop_id LIKE '0%';

-- 9. Welke vertalingen zijn er, per tabel, veld en taal?
--    Verwacht: stop_name 1.089 fr + 1.089 nl, route_long_name 84 fr + 84 nl.
SELECT table_name, field_name, language, COUNT(*) AS aantal
FROM   stg_translations
GROUP  BY table_name, field_name, language
ORDER  BY table_name, field_name, language;
