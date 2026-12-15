-- =====================================================================
-- 03_controle_transformatie.sql
-- Uitvoeren als: MIVB, na 04_transformatie.sql, als script (F5)
--
-- Wat:    is de omzetting (04) gelukt? Is alle data meegekomen, kloppen
--         de weekdagen en vertalingen, en zijn de tijden juist omgerekend?
-- =====================================================================

-- 1. Is er onderweg niets verloren gegaan?
--    Per regel: het aantal rijen in staging naast het aantal in het model.
--    Beide getallen moeten gelijk zijn.
--    Weekdagen: in staging tellen we de enen in monday ... sunday (SUM van
--    de 7 kolommen), in het model de rijen in dienstregeling_dag. Verwacht: 839.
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

-- 1b. Hoeveel diensten per weekdag (0 = maandag ... 6 = zondag)?
--     Verwacht (nageteld in calendar.txt): 125 voor maandag tot vrijdag,
--     106 op zaterdag, 108 op zondag.
--     Dat zijn alle diensten over de hele periode. Op één concrete dag
--     rijden er minder (test 05: 75 op een gewone woensdag).
SELECT weekdag, COUNT(*) AS aantal_diensten
FROM   dienstregeling_dag
GROUP  BY weekdag
ORDER  BY weekdag;

-- 2. Welke vervoerstypes zijn er, en hoeveel lijnen heeft elk?
--    Verwacht: Tram 18, Metro 4, Bus 64.
--    LEFT JOIN: een type zonder lijnen zou toch getoond worden (met 0).
SELECT v.type_id, v.naam, COUNT(l.lijn_id) AS aantal_lijnen
FROM   vervoerstype v
LEFT JOIN lijn l ON l.type_id = v.type_id
GROUP  BY v.type_id, v.naam
ORDER  BY v.type_id;

-- 3. Zijn de vertalingen gelukt?
--    3a. Hoeveel haltes en lijnen hebben geen Nederlandse naam?
--        Verwacht bij de lijnen: 2 (84 van de 86 lijnen hebben een vertaling).
SELECT (SELECT COUNT(*) FROM halte WHERE naam_nl IS NULL) AS haltes_zonder_nl,
       (SELECT COUNT(*) FROM lijn  WHERE lange_naam_nl IS NULL) AS lijnen_zonder_nl
FROM dual;

--    3b. Tien voorbeelden waar FR en NL verschillen: klopt de koppeling?
SELECT halte_id, naam_fr, naam_nl
FROM   halte
WHERE  naam_nl <> naam_fr
FETCH FIRST 10 ROWS ONLY;

-- 4. Zijn perrons gekoppeld aan hun station?
--    Verwacht: 70 stations (locatietype 1).
SELECT (SELECT COUNT(*) FROM halte WHERE locatietype = 1)        AS stations,
       (SELECT COUNT(*) FROM halte WHERE station_id IS NOT NULL) AS perrons_met_station
FROM dual;

-- 5. Klopt de omzetting van tijd naar seconden?
--    Het allerlaatste vertrek, met de originele tekst ernaast.
--    Verwacht: 27:58:00 -> 100680 s -> uur 27, minuut 58.
--    TRUNC(sec / 3600) = uren; TRUNC(MOD(sec, 3600) / 60) = minuten.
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
--    num_rows ingevuld en last_analyzed van vandaag.
SELECT table_name, num_rows, last_analyzed
FROM   user_tables
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
ORDER  BY table_name;
