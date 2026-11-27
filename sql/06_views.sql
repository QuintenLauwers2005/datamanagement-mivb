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
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. v_actieve_dienst: welke dienstregeling rijdt op welke dag?
--    GTFS zegt dat nogal omslachtig: "rijdt op weekdagen van datum A tot
--    B, behalve op die dag, en ook nog op die andere dag". Deze view maakt
--    daar een simpele lijst van: (datum, service_id).
--
--    * CONNECT BY LEVEL maakt één rij per dag, van de vroegste startdatum
--      tot de laatste einddatum.
--    * datum - TRUNC(datum, 'IW') geeft 0 voor maandag tot 6 voor zondag.
--      'IW' (ISO-week) begint altijd op maandag, wat de taalinstellingen
--      ook zijn.
--    * Eerste deel: gewone dagen volgens de weekdagen, zonder de
--      geschrapte dagen (type 2).
--    * Tweede deel: de extra dagen (type 1).
--    * UNION (en niet UNION ALL) haalt dubbels weg, voor als een dag
--      zowel gewoon als extra vermeld staat.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_actieve_dienst AS
WITH dagen AS (
  SELECT (SELECT MIN(startdatum) FROM dienstregeling) + LEVEL - 1 AS datum
  FROM   dual
  CONNECT BY LEVEL <= (SELECT MAX(einddatum) - MIN(startdatum) + 1 FROM dienstregeling)
)
SELECT d.datum, dr.service_id
FROM   dagen d
JOIN   dienstregeling dr ON d.datum BETWEEN dr.startdatum AND dr.einddatum
WHERE  DECODE(d.datum - TRUNC(d.datum, 'IW'),
              0, dr.maandag, 1, dr.dinsdag, 2, dr.woensdag, 3, dr.donderdag,
              4, dr.vrijdag, 5, dr.zaterdag, 6, dr.zondag) = 1
AND    NOT EXISTS (SELECT 1
                   FROM   dienstregeling_uitzondering u
                   WHERE  u.service_id = dr.service_id
                   AND    u.datum = d.datum
                   AND    u.uitzonderingstype = 2)
UNION
SELECT u.datum, u.service_id
FROM   dienstregeling_uitzondering u
WHERE  u.uitzonderingstype = 1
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
JOIN   v_actieve_dienst a  ON a.service_id = r.service_id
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
JOIN   v_actieve_dienst a  ON a.service_id = r.service_id
GROUP  BY a.datum, l.lijn_id, l.korte_naam, vt.naam, TRUNC(s.start_sec / 3600)
WITH READ ONLY;

-- ---------------------------------------------------------------------
-- 4. v_actieve_storingen: lopende storingen
--    Toont enkel storingen die nog ACTIEF zijn, met de leesbare lijn- en
--    haltenaam erbij. Het logboek en opgeloste storingen blijven verborgen.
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
COMMENT ON TABLE v_actieve_dienst          IS 'Welke dienstregelingen rijden op welke datum (calendar + calendar_dates uitgerekend)';
COMMENT ON TABLE v_vertrekken              IS 'Alle vertrekken per halte en dienstdag, met lijn, bestemming en echt vertrekmoment';
COMMENT ON TABLE v_ritten_per_lijn_per_uur IS 'Rapport: aantal ritten per lijn, dienstdag en uur';
COMMENT ON TABLE v_actieve_storingen       IS 'Lopende storingen met leesbare lijn- en haltenamen';
