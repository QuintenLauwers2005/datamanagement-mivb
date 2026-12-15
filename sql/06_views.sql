-- =====================================================================
-- 06_views.sql
-- Uitvoeren als: MIVB, na 05_indexen.sql, als script (F5)
--
-- Wat:    een view = een opgeslagen query die je gebruikt alsof het een
--         tabel is. Er zit geen eigen data in: bij elke opvraging wordt
--         de query opnieuw uitgevoerd.
-- Waarom: * eenvoud: de app hoeft niet te weten hoe dienstregelingen,
--           uitzonderingen en seconden sinds middernacht werken;
--         * beveiliging: gebruikers krijgen rechten op de views (09), niet
--           op de tabellen.
-- Leeswijzer:
--   CREATE OR REPLACE  het script mag opnieuw draaien
--   WITH READ ONLY     via de view kan niemand iets wijzigen
--   MATERIALIZED VIEW  uitzondering: bewaart haar resultaat wel (deel 1)
-- =====================================================================

-- 0. Opruimen: een materialized view kent geen CREATE OR REPLACE
--    Na 02 bestaat ze niet meer: ORA-12003. Normaal, het script loopt verder.
DROP MATERIALIZED VIEW mv_actieve_dienst;

-- ---------------------------------------------------------------------
-- 1. mv_actieve_dienst: welke dienst rijdt op welke datum?
--    Resultaat: een lijst (datum, service_id), ± 2.100 rijen.
--
--    De query in stappen (WITH geeft elke stap een naam):
--    * periode: de eerste en de laatste dag van alle dienstregelingen.
--    * dagen:   één rij per dag in die periode.
--               CONNECT BY LEVEL <= n herhaalt een rij n keer, en LEVEL
--               telt mee: 1, 2, 3 ... Dus eerste + LEVEL - 1 = elke datum.
--    * Deel 1 van de UNION: de gewone dagen. Een dienst rijdt op een datum als
--      - de datum in zijn periode ligt (BETWEEN);
--      - die weekdag in dienstregeling_dag staat. datum - TRUNC(datum, 'IW')
--        geeft 0 (maandag) tot 6 (zondag); 'IW' = ISO-week, begint op maandag;
--      - de dag niet geschrapt is (NOT EXISTS uitzondering van type 2).
--    * Deel 2 van de UNION: de extra dagen (uitzondering van type 1).
--    * UNION (niet UNION ALL) haalt dubbels weg.
--
--    Waarom MATERIALIZED? Het resultaat wordt bewaard in een echte tabel.
--    Oracle rekent het niet bij elke vraag opnieuw uit en heeft er echte
--    statistieken op, dus schat hij het aantal diensten juist
--    (zie docs/ontwerpkeuzes.md en tests/10_performantie_mv.sql).
--    * BUILD IMMEDIATE   meteen vullen.
--    * REFRESH COMPLETE  bij verversen alles opnieuw uitrekenen (± 0,2 s).
--                        FAST (enkel de wijzigingen) kan niet met CONNECT BY
--                        en NOT EXISTS.
--    * ON DEMAND         enkel verversen als wij het vragen: 04 doet dat na
--                        elke import. Oracle waarschuwt niet als je het vergeet.
-- ---------------------------------------------------------------------
CREATE MATERIALIZED VIEW mv_actieve_dienst
BUILD IMMEDIATE
REFRESH COMPLETE ON DEMAND
AS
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

-- Unieke index op (datum, service_id)
-- * Elke dienst maar één keer per dag.
-- * De app zoekt altijd op één datum: met datum vooraan vindt Oracle die snel.
CREATE UNIQUE INDEX uk_mv_actieve_dienst ON mv_actieve_dienst (datum, service_id);

-- Statistieken: nu weet Oracle hoeveel diensten er per dag rijden.
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'MV_ACTIEVE_DIENST');

-- v_actieve_dienst: een dunne view op de materialized view.
-- Bestaat nog zodat de rechten van de analist (09) en test 05 blijven werken.
CREATE OR REPLACE VIEW v_actieve_dienst AS
SELECT datum, service_id
FROM   mv_actieve_dienst
WITH READ ONLY;

-- ---------------------------------------------------------------------
-- 2. v_vertrekken: alle vertrekken per halte en per dag (hoofdview van de app)
--    * JOINs: doortocht -> rit -> lijn -> vervoerstype, de halte, en de
--      dagen waarop de dienst van de rit rijdt (mv_actieve_dienst).
--    * COALESCE(naam_nl, naam_fr): geen Nederlandse naam? Dan de Franse.
--    * vertrektijd_gtfs: de tijd als tekst, bv. 27:58.
--        TRUNC(sec / 3600)          = uren
--        MOD(TRUNC(sec / 60), 60)   = minuten (rest na de volle uren)
--        LPAD(..., 2, '0')          = altijd 2 cijfers (8 -> 08)
--    * vertrekmoment = dienstdag + seconden / 86400 (een dag = 86400 s).
--      Zo wordt "27:58 op 18/03" netjes "19/03 om 03:58".
--    * WHERE EXISTS: enkel als er nog een halte verderop in de rit is
--      (volgnummer groter). De eindhalte is een aankomst, geen vertrek.
--
--    Zo gebruikt de app hem (dat past precies op de kernindex uit 05):
--      SELECT * FROM v_vertrekken
--      WHERE  dienstdag = :datum AND halte_id = :halte AND vertrek_sec >= :nu
--      ORDER  BY vertrek_sec FETCH FIRST 10 ROWS ONLY;
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_vertrekken AS
SELECT a.datum                                   AS dienstdag,
       d.halte_id,
       COALESCE(h.naam_nl, h.naam_fr)            AS halte_naam_nl,
       h.naam_fr                                 AS halte_naam_fr,
       d.vertrek_sec,
       LPAD(TRUNC(d.vertrek_sec / 3600), 2, '0') || ':' ||
       LPAD(MOD(TRUNC(d.vertrek_sec / 60), 60), 2, '0') AS vertrektijd_gtfs,
       a.datum + d.vertrek_sec / 86400           AS vertrekmoment,
       l.lijn_id,
       l.korte_naam                              AS lijn,
       vt.naam                                   AS vervoerstype,
       l.kleur,
       r.rit_id,
       r.bestemming,
       r.richting,
       d.volgnummer
FROM   doortocht d
JOIN   rit r               ON r.rit_id     = d.rit_id
JOIN   lijn l              ON l.lijn_id    = r.lijn_id
JOIN   vervoerstype vt     ON vt.type_id   = l.type_id
JOIN   halte h             ON h.halte_id   = d.halte_id
JOIN   mv_actieve_dienst a ON a.service_id = r.service_id
WHERE  EXISTS (SELECT 1
                   FROM   doortocht d2
                   WHERE  d2.rit_id     = d.rit_id
                   AND    d2.volgnummer > d.volgnummer)
WITH READ ONLY;

-- ---------------------------------------------------------------------
-- 3. v_ritten_per_lijn_per_uur: rapport voor de analist
--    Hoeveel ritten vertrekken er per lijn, per dag en per uur?
--    * Subquery s: per rit het vroegste vertrek = het startuur van de rit.
--    * TRUNC(start_sec / 3600) = het uur. Kan 24 tot 27 zijn (nachtritten).
--    * GROUP BY + COUNT(*): tel de ritten per dag, lijn en uur.
--    Telt over 1,5 miljoen doortochten: een paar seconden, oké voor een rapport.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_ritten_per_lijn_per_uur AS
SELECT a.datum                          AS dienstdag,
       l.lijn_id,
       l.korte_naam                     AS lijn,
       vt.naam                          AS vervoerstype,
       TRUNC(s.start_sec / 3600)        AS uur,
       COUNT(*)                         AS aantal_ritten
FROM   (SELECT rit_id, MIN(vertrek_sec) AS start_sec
        FROM   doortocht
        GROUP  BY rit_id) s
JOIN   rit r               ON r.rit_id     = s.rit_id
JOIN   lijn l              ON l.lijn_id    = r.lijn_id
JOIN   vervoerstype vt     ON vt.type_id   = l.type_id
JOIN   mv_actieve_dienst a ON a.service_id = r.service_id
GROUP  BY a.datum, l.lijn_id, l.korte_naam, vt.naam, TRUNC(s.start_sec / 3600)
WITH READ ONLY;

-- ---------------------------------------------------------------------
-- 4. v_actieve_storingen: lopende storingen met leesbare namen
--    * WHERE status = 'ACTIEF': opgeloste storingen blijven verborgen.
--    * LEFT JOIN: een storing gaat soms enkel over een lijn of enkel over
--      een halte. Met een gewone JOIN zou ze dan wegvallen.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_actieve_storingen AS
SELECT s.storing_id,
       s.omschrijving,
       s.start_tijd,
       s.lijn_id,
       l.korte_naam                     AS lijn,
       s.halte_id,
       COALESCE(h.naam_nl, h.naam_fr)   AS halte_naam_nl,
       h.naam_fr                        AS halte_naam_fr
FROM   storing s
LEFT JOIN lijn  l ON l.lijn_id  = s.lijn_id
LEFT JOIN halte h ON h.halte_id = s.halte_id
WHERE  s.status = 'ACTIEF'
WITH READ ONLY;

-- 5. Beschrijvingen in de databank zelf (USER_TAB_COMMENTS, USER_MVIEW_COMMENTS)
COMMENT ON MATERIALIZED VIEW mv_actieve_dienst IS 'Welke dienstregelingen rijden op welke datum (calendar + calendar_dates uitgerekend); ververst door 04_transformatie.sql';
COMMENT ON TABLE v_actieve_dienst          IS 'Welke dienstregelingen rijden op welke datum (leest uit mv_actieve_dienst)';
COMMENT ON TABLE v_vertrekken              IS 'Alle vertrekken per halte en dienstdag, met lijn, bestemming en echt vertrekmoment';
COMMENT ON TABLE v_ritten_per_lijn_per_uur IS 'Rapport: aantal ritten per lijn, dienstdag en uur';
COMMENT ON TABLE v_actieve_storingen       IS 'Lopende storingen met leesbare lijn- en haltenamen';
