-- =====================================================================
-- 05_controle_views.sql
-- Uit te voeren als MIVB na 06_views.sql, als script (F5)
--
-- Hier testen we of de views doen wat ze moeten doen: kloppen de
-- resultaten, gebruikt de app-view de index, en kan je echt niets
-- wijzigen via een view?
--
-- De dataset loopt van 16/03/2026 tot 12/04/2026. Vandaag valt daar
-- buiten, dus testen we met woensdag 18 maart 2026.
-- =====================================================================

-- 1. Welke views bestaan er?
--    In read_only moet overal Y staan (door WITH READ ONLY).
SELECT view_name, read_only FROM user_views ORDER BY view_name;

-- 2. Hoeveel dienstregelingen rijden er per dag? (eerste twee weken)
--    Je zou een duidelijk verschil moeten zien tussen weekdagen en weekend.
SELECT datum,
       TO_CHAR(datum, 'DY', 'NLS_DATE_LANGUAGE=DUTCH') AS dag,
       COUNT(*) AS diensten
FROM   v_actieve_dienst
WHERE  datum BETWEEN DATE '2026-03-16' AND DATE '2026-03-29'
GROUP  BY datum
ORDER  BY datum;

-- 3. De hoofdvraag van de app
--    De 10 volgende vertrekken aan Montgomery (halte 0089) op woensdag
--    18/03, vanaf 08:00.
SELECT vertrektijd_gtfs, lijn, vervoerstype, bestemming, halte_naam_nl
FROM   v_vertrekken
WHERE  dienstdag   = DATE '2026-03-18'
AND    halte_id    = '0089'
AND    vertrek_sec >= 8 * 3600
ORDER  BY vertrek_sec
FETCH FIRST 10 ROWS ONLY;

-- 4. Nachtritten
--    Zet de GTFS-tijd (na 24:00) naast het echte moment. Bv. 25:10 op
--    18/03 moet als 19/03 01:10 verschijnen.
--    We kijken maar naar 200 haltes, anders duurt het te lang.
SELECT dienstdag,
       vertrektijd_gtfs,
       TO_CHAR(vertrekmoment, 'DD/MM/YYYY HH24:MI') AS echt_vertrekmoment,
       lijn, halte_naam_nl
FROM   v_vertrekken
WHERE  dienstdag = DATE '2026-03-18'
AND    vertrek_sec >= 24 * 3600
AND    halte_id IN (SELECT halte_id FROM halte WHERE locatietype = 0 FETCH FIRST 200 ROWS ONLY)
ORDER  BY vertrek_sec DESC
FETCH FIRST 5 ROWS ONLY;

-- 5. Gebruikt de view de index? (plan van query 3)
--    Verwacht: INDEX RANGE SCAN op IDX_DOORTOCHT_HALTE_VERTREK.
--    Oracle "plakt" de view in je query (view merging), alsof je alle
--    joins zelf had uitgeschreven. Daardoor kan hij de index gewoon
--    gebruiken.
EXPLAIN PLAN FOR
SELECT vertrektijd_gtfs, lijn, bestemming
FROM   v_vertrekken
WHERE  dienstdag   = DATE '2026-03-18'
AND    halte_id    = '0089'
AND    vertrek_sec >= 8 * 3600
ORDER  BY vertrek_sec
FETCH FIRST 10 ROWS ONLY;

SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +ROWS +COST'));

-- 6. Rapport voor de analist: hoeveel ritten per uur op lijn 1 op 18/03?
SELECT uur, aantal_ritten
FROM   v_ritten_per_lijn_per_uur
WHERE  dienstdag = DATE '2026-03-18'
AND    lijn_id   = '1'
ORDER  BY uur;

-- 7. Actieve storingen
--    We voegen een teststoring toe, kijken of ze in de view verschijnt,
--    en draaien alles terug (ROLLBACK).
INSERT INTO storing (lijn_id, omschrijving) VALUES ('1', 'Test: vertraging door technisch defect');
SELECT storing_id, lijn, halte_naam_nl, omschrijving FROM v_actieve_storingen;
ROLLBACK;

-- 8. Kan je iets wijzigen via een view?
--    Dit MOET mislukken, door WITH READ ONLY.
--    Verwachte fout: ORA-42399: cannot perform a DML operation on a read-only view
UPDATE v_actieve_storingen SET omschrijving = 'mag niet';
ROLLBACK;

-- ---------------------------------------------------------------------
-- 9 en 10: Paasmaandag 6 april 2026 (zie docs/use_case.md)
--   Op een feestdag rijdt de MIVB anders. We kijken of de view dat juist
--   verwerkt. Beide queries delen diensten op in drie soorten:
--     weekdagdienst = rijdt op maandag, niet op zondag
--     zondagsdienst = rijdt op zondag, niet op maandag
--     ander         = al de rest
--   Hoe weten we of een dienst op maandag rijdt? We tellen of er in
--   dienstregeling_dag een rij is met weekdag 0 (maandag) of 6 (zondag).
--   Dat geeft 1 of 0: een dag kan maar één keer per dienst voorkomen
--   (primaire sleutel). Diensten die enkel via uitzonderingen rijden,
--   hebben geen rijen in dienstregeling_dag en worden dus "ander".
--   De verwachte aantallen komen uit de GTFS-bestanden (calendar.txt en
--   calendar_dates.txt). Kijk ze na met een run.
-- ---------------------------------------------------------------------

-- 9. Wat staat er in de uitzonderingen voor 06/04?
--    Welke diensten worden geschrapt (type 2) en welke komen erbij (type 1)?
--    Verwacht: type 1 = 69 zondagsdiensten, type 2 = 99 weekdagdiensten.
WITH dagen AS (
  SELECT dr.service_id,
         (SELECT COUNT(*) FROM dienstregeling_dag dd
          WHERE  dd.service_id = dr.service_id AND dd.weekdag = 0) AS maandag,
         (SELECT COUNT(*) FROM dienstregeling_dag dd
          WHERE  dd.service_id = dr.service_id AND dd.weekdag = 6) AS zondag
  FROM   dienstregeling dr
),
soort AS (
  SELECT service_id,
         CASE WHEN maandag = 1 AND zondag = 0 THEN 'weekdagdienst'
              WHEN zondag = 1 AND maandag = 0 THEN 'zondagsdienst'
              ELSE 'ander' END AS soort
  FROM   dagen
)
SELECT u.uitzonderingstype, s.soort, COUNT(*) AS aantal
FROM   dienstregeling_uitzondering u
JOIN   soort s ON s.service_id = u.service_id
WHERE  u.datum = DATE '2026-04-06'
GROUP  BY u.uitzonderingstype, s.soort
ORDER  BY 1, 2;

-- 10. Wat maakt v_actieve_dienst daarvan?
--     Paasmaandag naast een gewone zondag (22/03) en een gewone
--     maandag (30/03).
--     Verwacht: 22/03 = 69 zondagsdiensten
--               30/03 = 75 weekdagdiensten
--               06/04 = 69 zondagsdiensten -> Paasmaandag rijdt als een zondag
--
--     Maar waarom worden er op 06/04 99 weekdagdiensten geschrapt, als er
--     op een gewone maandag maar 75 rijden?
--     Volgens het weekpatroon zijn er elke maandag 99 weekdagdiensten
--     geldig. Maar calendar_dates schrapt er op een gewone maandag al 24
--     (bv. op 30/03). Op 06/04 worden ze alle 99 geschrapt. Voor die 24
--     maakt dat dus geen verschil met een gewone maandag.
WITH dagen AS (
  SELECT dr.service_id,
         (SELECT COUNT(*) FROM dienstregeling_dag dd
          WHERE  dd.service_id = dr.service_id AND dd.weekdag = 0) AS maandag,
         (SELECT COUNT(*) FROM dienstregeling_dag dd
          WHERE  dd.service_id = dr.service_id AND dd.weekdag = 6) AS zondag
  FROM   dienstregeling dr
),
soort AS (
  SELECT service_id,
         CASE WHEN maandag = 1 AND zondag = 0 THEN 'weekdagdienst'
              WHEN zondag = 1 AND maandag = 0 THEN 'zondagsdienst'
              ELSE 'ander' END AS soort
  FROM   dagen
)
SELECT a.datum, s.soort, COUNT(*) AS aantal
FROM   v_actieve_dienst a
JOIN   soort s ON s.service_id = a.service_id
WHERE  a.datum IN (DATE '2026-03-22', DATE '2026-03-30', DATE '2026-04-06')
GROUP  BY a.datum, s.soort
ORDER  BY 1, 2;
