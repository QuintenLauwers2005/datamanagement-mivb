-- =====================================================================
-- 06_views.sql
-- Uit te voeren als MIVB, NA 05_indexen.sql, als script (F5)
--
-- Een view is een opgeslagen query die je kan gebruiken alsof het een
-- tabel is. Er zit geen eigen data in: bij elke opvraging wordt de query
-- gewoon uitgevoerd.
--
-- Waarom views?
-- * Eenvoud: de app hoeft niet te weten hoe dienstregelingen,
--   uitzonderingen en seconden sinds middernacht werken.
-- * Beveiliging: in 09_grants.sql krijgen gebruikers rechten op de views,
--   niet op de tabellen. Zo zien ze enkel wat ze mogen zien.
--
-- CREATE OR REPLACE: je kan het script opnieuw draaien.
-- WITH READ ONLY: via deze views kan niemand data wijzigen.
--
-- Eén uitzondering: mv_actieve_dienst is een MATERIALIZED view. Die
-- bewaart haar resultaat wel, zie deel 1.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Opruimen
--    Een materialized view kent geen CREATE OR REPLACE, dus eerst weg.
--    Na 02 bestaat ze niet meer (02 ruimt ze op). Dan geeft deze regel een
--    foutmelding (ORA-12003). Dat is normaal: het script loopt verder.
-- ---------------------------------------------------------------------
DROP MATERIALIZED VIEW mv_actieve_dienst;

-- ---------------------------------------------------------------------
-- 1. mv_actieve_dienst: welke dienstregeling rijdt op welke dag?
--    GTFS zegt dat nogal omslachtig: "rijdt op weekdagen van datum A tot
--    B, behalve op die dag, en ook nog op die andere dag". Dit maakt
--    daar een simpele lijst van: (datum, service_id).
--
--    De query in stappen (WITH geeft elke stap een naam):
--    * periode: de eerste en de laatste dag van de dienstregeling.
--    * dagen: één rij per dag in die periode. CONNECT BY LEVEL herhaalt
--      een rij tot er genoeg zijn; LEVEL telt mee: 1, 2, 3, ...
--      eerste + LEVEL - 1 geeft dan elke datum (16/03, 17/03, ...).
--    * Daarna: welke diensten rijden op die dag?
--      - de datum ligt in de periode van de dienst;
--      - de weekdag staat in dienstregeling_dag.
--        datum - TRUNC(datum, 'IW') geeft 0 voor maandag tot 6 voor zondag
--        ('IW' = ISO-week, begint altijd op maandag);
--      - en de dag is niet geschrapt (geen uitzondering van type 2).
--    * Tweede deel: de extra dagen (uitzondering van type 1).
--    * UNION (en niet UNION ALL) haalt dubbels weg, voor als een dag
--      zowel gewoon als extra vermeld staat.
--
--    Waarom een MATERIALIZED view?
--    Vroeger was dit een gewone view. Die rekende bij elke vraag van de
--    app alles opnieuw uit. In die versie stonden de weekdagen nog in 7
--    kolommen en koos een DECODE de juiste kolom. Oracle schatte het
--    aantal diensten daardoor fout (3 of 13 in plaats van 75), en koos
--    een slecht plan: soms zonder de kernindex, soms met de kernindex
--    maar zonder STOPKEY (zie docs/ontwerpkeuzes.md).
--    Een materialized view bewaart het resultaat (± 2.000 rijen) in een
--    echte tabel. Daarop heeft Oracle echte statistieken, en hoeft hij
--    niets meer uit te rekenen.
--
--    * BUILD IMMEDIATE: meteen vullen bij het aanmaken.
--    * REFRESH COMPLETE: bij verversen alles opnieuw uitrekenen. Een
--      FAST (enkel de wijzigingen) refresh kan niet: de query heeft
--      UNION, CONNECT BY en NOT EXISTS (getest met EXPLAIN_MVIEW in
--      tests/10_performantie_mv.sql). Alles opnieuw duurt 0,14 à 0,24 s.
--    * ON DEMAND: enkel verversen als wij het vragen. De dienstregeling
--      verandert enkel bij een import, dus 04_transformatie.sql ververst
--      ze op het einde. ON COMMIT is niet nodig: buiten de import
--      verandert er niets.
--    * Let op: Oracle houdt voor deze MV niet bij of ze verouderd is
--      (staleness UNKNOWN). Verversen moet dus echt in het importscript.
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
-- * Elke dienst mag maar één keer per dag voorkomen: de index bewaakt dat.
-- * De app zoekt altijd op één datum: met datum vooraan vindt Oracle
--   meteen de diensten van die dag.
CREATE UNIQUE INDEX uk_mv_actieve_dienst ON mv_actieve_dienst (datum, service_id);

-- Statistieken: daar draait het net om. Nu weet Oracle hoeveel diensten
-- er per dag rijden.
EXEC DBMS_STATS.GATHER_TABLE_STATS(USER, 'MV_ACTIEVE_DIENST');

-- v_actieve_dienst blijft bestaan als gewone view op de materialized
-- view. Zo blijven de rechten van de analist (09) en test 05 werken.
CREATE OR REPLACE VIEW v_actieve_dienst AS
SELECT datum, service_id
FROM   mv_actieve_dienst
WITH READ ONLY;

-- ---------------------------------------------------------------------
-- 2. v_vertrekken: alle vertrekken per halte en per dag
--    De hoofdview van de app: lijn, vervoerstype, kleur, bestemming en
--    haltenaam in FR en NL.
--
--    * vertrektijd_gtfs: de tijd zoals in GTFS, bv. 27:58.
--    * vertrekmoment: het echte tijdstip. dienstdag + seconden/86400
--      maakt van "27:58 op 18/03" netjes "19/03 om 03:58".
--    * halte_naam_nl: valt terug op de Franse naam als er geen NL is.
--    * De laatste halte van een rit telt niet mee: daar kan je niet meer
--      opstappen. De controle ("is er nog een halte verderop in deze
--      rit?") gebruikt de primaire sleutel en is dus snel.
--
--    Zo gebruikt de app hem:
--      SELECT * FROM v_vertrekken
--      WHERE  dienstdag = :datum AND halte_id = :halte AND vertrek_sec >= :nu
--      ORDER  BY vertrek_sec FETCH FIRST 10 ROWS ONLY;
--    Dat gebruikt precies de index idx_doortocht_halte_vertrek uit 05.
--    De actieve diensten komen uit de materialized view (deel 1).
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
--
--    * Het vertrekuur van een rit = zijn vroegste vertrek.
--    * Het uur kan 24 tot 27 zijn: nachtritten die nog bij de vorige dag
--      horen.
--    * Telt over 1,5 miljoen doortochten, dus duurt een paar seconden.
--      Voor een rapport is dat oké. Moet het sneller, dan kan een
--      materialized view: die bewaart het resultaat en wordt enkel
--      ververst na een nieuwe import.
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
-- 4. v_actieve_storingen: lopende storingen
--    Toont enkel storingen die nog ACTIEF zijn, met de leesbare lijn- en
--    haltenaam erbij. Opgeloste storingen blijven verborgen.
--    LEFT JOIN, want een storing kan over enkel een lijn of enkel een
--    halte gaan.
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

-- 5. Beschrijvingen in de database zelf, zodat je later kan opzoeken
--    waarvoor elke view dient.
COMMENT ON MATERIALIZED VIEW mv_actieve_dienst IS 'Welke dienstregelingen rijden op welke datum (calendar + calendar_dates uitgerekend); ververst door 04_transformatie.sql';
COMMENT ON TABLE v_actieve_dienst          IS 'Welke dienstregelingen rijden op welke datum (leest uit mv_actieve_dienst)';
COMMENT ON TABLE v_vertrekken              IS 'Alle vertrekken per halte en dienstdag, met lijn, bestemming en echt vertrekmoment';
COMMENT ON TABLE v_ritten_per_lijn_per_uur IS 'Rapport: aantal ritten per lijn, dienstdag en uur';
COMMENT ON TABLE v_actieve_storingen       IS 'Lopende storingen met leesbare lijn- en haltenamen';
