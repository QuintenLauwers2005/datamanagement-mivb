-- =====================================================================
-- 02_controle_model.sql
-- Uit te voeren als MIVB na 02_model_tabellen.sql, als script (F5)
--
-- Hier controleren we of het datamodel goed opgebouwd is. Dat doen we
-- via de data dictionary: de tabellen waarin Oracle zelf bijhoudt welke
-- tabellen, regels, indexen en identity-kolommen er bestaan
-- (USER_TABLES, USER_CONSTRAINTS, ...).
-- Op het einde testen we ook of de identity-kolom en een regel echt werken.
-- =====================================================================

-- 1. Welke tabellen bestaan er? (de staging-tabellen laten we weg)
--    Verwacht: 11 tabellen, waaronder DIENSTREGELING_DAG.
SELECT table_name
FROM   user_tables
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
ORDER  BY table_name;

-- 2. Hoeveel regels (constraints) heeft elke tabel, per soort?
--    P = primaire sleutel, R = foreign key, U = uniek,
--    C = check of NOT NULL
SELECT table_name, constraint_type, COUNT(*) AS aantal
FROM   user_constraints
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
GROUP  BY table_name, constraint_type
ORDER  BY table_name, constraint_type;

-- 3. Alle foreign keys: welke tabel verwijst naar welke?
--    delete_rule toont of er CASCADE op staat (wat er gebeurt als je de
--    rij verwijdert waarnaar verwezen wordt).
SELECT c.table_name, c.constraint_name, p.table_name AS verwijst_naar, c.delete_rule
FROM   user_constraints c
JOIN   user_constraints p ON p.constraint_name = c.r_constraint_name
WHERE  c.constraint_type = 'R'
ORDER  BY c.table_name;

-- 4. Welke indexen heeft Oracle zelf gemaakt?
--    Dat gebeurt automatisch voor primaire en unieke sleutels. Draai je
--    dit na 05_indexen.sql, dan zie je ook onze eigen indexen.
SELECT table_name, index_name, uniqueness
FROM   user_indexes
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
ORDER  BY table_name;

-- 5. Welke kolommen zijn een IDENTITY-kolom?
--    Verwacht: twee rijen (gebruiker_id en storing_id), allebei
--    met generation_type ALWAYS. In sequence_name zie je de teller die
--    Oracle er zelf voor maakte (ISEQ$$_...).
SELECT table_name, column_name, generation_type, sequence_name
FROM   user_tab_identity_cols
ORDER  BY table_name;

-- 6. Test: een gebruiker toevoegen zonder id
--    De identity-kolom moet het id vanzelf invullen.
--    ROLLBACK op het einde: de testrij willen we niet bewaren.
INSERT INTO gebruiker (email, naam) VALUES ('test@voorbeeld.be', 'Testgebruiker');
SELECT gebruiker_id, email, aangemaakt_op FROM gebruiker;
ROLLBACK;

-- 7. Test: zelf een id meegeven
--    Dit MOET mislukken, door GENERATED ALWAYS: enkel Oracle kiest het id.
--    Verwachte fout: ORA-32795: cannot insert into a generated always identity column
INSERT INTO gebruiker (gebruiker_id, email) VALUES (999, 'zelf@voorbeeld.be');
ROLLBACK;

-- 8. Test: een storing zonder lijn en zonder halte
--    Dit MOET mislukken: een storing gaat altijd over een lijn of halte.
--    Verwachte fout: ORA-02290: check constraint (MIVB.CK_STORING_DOEL) violated
INSERT INTO storing (omschrijving) VALUES ('Deze insert hoort te falen');
ROLLBACK;

-- 9. Test: de weekdagen van een dienst
--    Eerst een testdienst, dan twee weekdagen:
--    * weekdag 2 (woensdag) moet lukken;
--    * weekdag 7 MOET mislukken: er zijn maar 7 dagen, 0 = maandag ... 6 = zondag.
--      Verwachte fout: ORA-02290: check constraint (MIVB.CK_DRD_WEEKDAG) violated
--    ROLLBACK op het einde: de testrijen willen we niet bewaren.
INSERT INTO dienstregeling (service_id, startdatum, einddatum)
VALUES ('TEST', DATE '2026-03-16', DATE '2026-04-12');
INSERT INTO dienstregeling_dag (service_id, weekdag) VALUES ('TEST', 2);
INSERT INTO dienstregeling_dag (service_id, weekdag) VALUES ('TEST', 7);
ROLLBACK;
