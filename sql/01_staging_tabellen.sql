-- =====================================================================
-- 01_staging_tabellen.sql
-- Uit te voeren als MIVB (connectie "MIVB project"), als script (F5)
--
-- De MIVB-data komt binnen als GTFS: een reeks tekstbestanden.
-- Hier maken we "wachtkamer"-tabellen (stg_...) waar die bestanden eerst
-- ruw in gekopieerd worden. Opkuisen doen we pas later, in script 04.
--
-- * Alle kolommen zijn tekst (VARCHAR2). Zo mislukt het inladen nooit
--   omdat een waarde niet past.
-- * De kolommen staan in dezelfde volgorde als in de GTFS-bestanden,
--   want SQL*Loader vult ze in op volgorde, niet op naam.
-- * agency, feed_info en shapes laden we niet in: niet nodig
--   (zie ontwerpkeuzes.md).
-- =====================================================================

-- 0. Opruimen
--    Gooit de staging-tabellen weg, zodat je het script opnieuw kan
--    draaien zonder "tabel bestaat al". PURGE: meteen weg, niet eerst
--    naar de prullenbak.
--    De allereerste keer bestaan ze nog niet. Dan geeft elke DROP een
--    foutmelding (ORA-00942). Dat is normaal: het script loopt verder.
DROP TABLE stg_routes         PURGE;
DROP TABLE stg_stops          PURGE;
DROP TABLE stg_calendar       PURGE;
DROP TABLE stg_calendar_dates PURGE;
DROP TABLE stg_trips          PURGE;
DROP TABLE stg_stop_times     PURGE;
DROP TABLE stg_translations   PURGE;

-- 1. Lijnen (routes.txt)
CREATE TABLE stg_routes (
  route_id          VARCHAR2(50),
  agency_id         VARCHAR2(50),
  route_short_name  VARCHAR2(50),
  route_long_name   VARCHAR2(255),
  route_desc        VARCHAR2(255),
  route_type        VARCHAR2(10),
  route_url         VARCHAR2(255),
  route_color       VARCHAR2(10),
  route_text_color  VARCHAR2(10)
);

-- 2. Haltes (stops.txt)
CREATE TABLE stg_stops (
  stop_id         VARCHAR2(50),
  stop_code       VARCHAR2(50),
  stop_name       VARCHAR2(255),
  stop_desc       VARCHAR2(255),
  stop_lat        VARCHAR2(20),
  stop_lon        VARCHAR2(20),
  zone_id         VARCHAR2(50),
  stop_url        VARCHAR2(255),
  location_type   VARCHAR2(10),
  parent_station  VARCHAR2(50)
);

-- 3. Dienstregeling: op welke weekdagen en in welke periode (calendar.txt)
CREATE TABLE stg_calendar (
  service_id  VARCHAR2(50),
  monday      VARCHAR2(5),
  tuesday     VARCHAR2(5),
  wednesday   VARCHAR2(5),
  thursday    VARCHAR2(5),
  friday      VARCHAR2(5),
  saturday    VARCHAR2(5),
  sunday      VARCHAR2(5),
  start_date  VARCHAR2(10),
  end_date    VARCHAR2(10)
);

-- 4. Uitzonderingen: extra of geschrapte dagen (calendar_dates.txt)
--    De kolom heet in GTFS "date", maar dat woord is gereserveerd in
--    Oracle. Daarom noemen we hem hier "datum".
CREATE TABLE stg_calendar_dates (
  service_id      VARCHAR2(50),
  datum           VARCHAR2(10),
  exception_type  VARCHAR2(5)
);

-- 5. Ritten (trips.txt)
CREATE TABLE stg_trips (
  route_id       VARCHAR2(50),
  service_id     VARCHAR2(50),
  trip_id        VARCHAR2(50),
  trip_headsign  VARCHAR2(255),
  direction_id   VARCHAR2(5),
  block_id       VARCHAR2(50),
  shape_id       VARCHAR2(50)
);

-- 6. Wanneer elke rit aan welke halte passeert (stop_times.txt)
--    Dit is verreweg de grootste: ongeveer 1,5 miljoen rijen.
CREATE TABLE stg_stop_times (
  trip_id         VARCHAR2(50),
  arrival_time    VARCHAR2(10),
  departure_time  VARCHAR2(10),
  stop_id         VARCHAR2(50),
  stop_sequence   VARCHAR2(10),
  pickup_type     VARCHAR2(5),
  drop_off_type   VARCHAR2(5),
  timepoint       VARCHAR2(5)
);

-- 7. Vertalingen: Franse en Nederlandse namen (translations.txt)
CREATE TABLE stg_translations (
  table_name   VARCHAR2(50),
  field_name   VARCHAR2(50),
  language     VARCHAR2(10),
  translation  VARCHAR2(500),
  field_value  VARCHAR2(500)
);
