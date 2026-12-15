-- =====================================================================
-- 03_controle_transformatie.sql
-- Uit te voeren als MIVB na 04_transformatie.sql, als script (F5)
--
-- Hier kijken we of de opkuisstap (script 04) goed gelukt is: is alle
-- data meegekomen, kloppen de vertalingen, en zijn de tijden juist
-- omgerekend naar seconden?
-- =====================================================================

-- 1. Is er onderweg niets verloren gegaan?
--    Telt de rijen in de staging-tabel en in de modeltabel naast elkaar.
--    Per lijn moeten beide getallen gelijk zijn.
--    De weekdagen tellen anders: in staging tellen we alle enen in de 7
--    kolommen (monday ... sunday), in het model de rijen in
--    dienstregeling_dag. Elke 1 moet precies één rij geworden zijn.
SELECT 'routes -> lijn'                 AS tabel, (SELECT COUNT(*) FROM stg_routes)         AS staging, (SELECT COUNT(*) FROM lijn)                        AS model FROM dual UNION ALL
SELECT 'stops -> halte',                          (SELECT COUNT(*) FROM stg_stops),                    (SELECT COUNT(*) FROM halte)                              FROM dual UNION ALL
SELECT 'calendar -> dienstregeling',              (SELECT COUNT(*) FROM stg_calendar),                 (SELECT COUNT(*) FROM dienstregeling)                     FROM dual UNION ALL
SELECT 'calendar (enen) -> dienstregeling_dag',
       (SELECT SUM(TO_NUMBER(monday) + TO_NUMBER(tuesday) + TO_NUMBER(wednesday) + TO_NUMBER(thursday)
                 + TO_NUMBER(friday) + TO_NUMBER(saturday) + TO_NUMBER(sunday)) FROM stg_calendar),
       (SELECT COUNT(*) FROM dienstregeling_dag)                                                                                                         FROM dual UNION ALL
SELECT 'calendar_dates -> uitzondering',          (SELECT COUNT(*) FROM stg_calendar_dates),           (SELECT COUNT(*) FROM dienstregeling_uitzondering)        FROM dual UNION ALL
SELECT 'trips -> rit',                            (SELECT COUNT(*) FROM stg_trips),                    (SELECT COUNT(*) FROM rit)                                FROM dual UNION ALL
SELECT 'stop_times -> doortocht',                 (SELECT COUNT(*) FROM stg_stop_times),               (SELECT COUNT(*) FROM doortocht)                          FROM dual;

-- 1b. Hoeveel diensten rijden er per weekdag (volgens het weekpatroon)?
--     0 = maandag ... 6 = zondag. Verwacht (nageteld in calendar.txt):
--     125 voor maandag tot vrijdag, 106 op zaterdag, 108 op zondag.
--     Samen 839, hetzelfde getal als in query 1.
--     Dit zijn alle diensten over de hele periode; op één concrete dag
--     rijden er minder (zie test 05: 75 op een gewone woensdag).
SELECT weekdag, COUNT(*) AS aantal_diensten
FROM   dienstregeling_dag
GROUP  BY weekdag
ORDER  BY weekdag;

-- 2. Welke vervoerstypes zijn er, en hoeveel lijnen heeft elk?
--    Je zou Tram, Metro en Bus moeten zien.
SELECT v.type_id, v.naam, COUNT(l.lijn_id) AS aantal_lijnen
FROM   vervoerstype v
LEFT JOIN lijn l ON l.type_id = v.type_id
GROUP  BY v.type_id, v.naam
ORDER  BY v.type_id;

-- 3. Zijn de vertalingen gelukt?
--    Eerst: hoeveel haltes en lijnen hebben geen Nederlandse naam?
SELECT (SELECT COUNT(*) FROM halte WHERE naam_nl IS NULL) AS haltes_zonder_nl,
       (SELECT COUNT(*) FROM lijn  WHERE lange_naam_nl IS NULL) AS lijnen_zonder_nl
FROM dual;

--    Daarna: een paar voorbeelden waar FR en NL echt verschillen,
--    om met eigen ogen te zien dat de koppeling klopt.
SELECT halte_id, naam_fr, naam_nl
FROM   halte
WHERE  naam_nl <> naam_fr
FETCH FIRST 10 ROWS ONLY;

-- 4. Zijn perrons gekoppeld aan hun station?
--    Hoeveel stations er zijn, en hoeveel haltes bij een station horen.
SELECT (SELECT COUNT(*) FROM halte WHERE locatietype = 1)        AS stations,
       (SELECT COUNT(*) FROM halte WHERE station_id IS NOT NULL) AS perrons_met_station
FROM dual;

-- 5. Klopt de omzetting van tijd naar seconden?
--    Neemt het allerlaatste vertrek en zet de originele tekst naast de
--    seconden. Dat is een nachtrit, dus vertrek_sec moet groter zijn dan
--    86400 (= 24 uur), en uur en minuut moeten overeenkomen met de tekst.
SELECT st.departure_time,
       d.vertrek_sec,
       TRUNC(d.vertrek_sec / 3600)          AS uur,
       TRUNC(MOD(d.vertrek_sec, 3600) / 60) AS minuut
FROM   doortocht d
JOIN   stg_stop_times st
       ON st.trip_id = d.rit_id AND TO_NUMBER(st.stop_sequence) = d.volgnummer
WHERE  d.vertrek_sec = (SELECT MAX(vertrek_sec) FROM doortocht)
FETCH FIRST 1 ROWS ONLY;

-- 6. Zijn de statistieken verzameld?
--    num_rows moet ingevuld zijn en last_analyzed recent. Zo weet Oracle
--    hoe groot elke tabel is en kan hij de snelste aanpak kiezen.
SELECT table_name, num_rows, last_analyzed
FROM   user_tables
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
ORDER  BY table_name;
