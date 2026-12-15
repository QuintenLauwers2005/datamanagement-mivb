-- =====================================================================
-- 02_controle_model.sql
-- Uitvoeren als: MIVB, na 02_model_tabellen.sql, als script (F5)
--
-- Wat:    is het datamodel goed opgebouwd? Query 1-5 lezen de data
--         dictionary: de tabellen waarin Oracle zelf bijhoudt welke
--         objecten er bestaan (USER_TABLES, USER_CONSTRAINTS, ...).
--         Query 6-9 testen of de identity-kolom en de regels echt werken.
-- Let op: query 7, 8 en 9 MOETEN een fout geven. Alles eindigt met ROLLBACK.
-- =====================================================================

-- 1. Welke tabellen bestaan er?
--    NOT LIKE 'STG\_%' ESCAPE '\': de staging-tabellen weglaten. ESCAPE is
--    nodig omdat _ in LIKE anders "eender welk teken" betekent.
--    Verwacht: 11 tabellen, waaronder DIENSTREGELING_DAG.
SELECT table_name
FROM   user_tables
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
ORDER  BY table_name;

-- 2. Hoeveel constraints heeft elke tabel, per soort?
--    P = primaire sleutel, R = foreign key, U = uniek, C = check of NOT NULL
SELECT table_name, constraint_type, COUNT(*) AS aantal
FROM   user_constraints
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
GROUP  BY table_name, constraint_type
ORDER  BY table_name, constraint_type;

-- 3. Alle foreign keys: welke tabel verwijst naar welke?
--    De join zoekt bij elke FK (c) de sleutel waarnaar hij verwijst (p).
--    delete_rule = CASCADE of NO ACTION (wat er gebeurt bij het verwijderen
--    van de ouderrij).
SELECT c.table_name, c.constraint_name, p.table_name AS verwijst_naar, c.delete_rule
FROM   user_constraints c
JOIN   user_constraints p ON p.constraint_name = c.r_constraint_name
WHERE  c.constraint_type = 'R'
ORDER  BY c.table_name;

-- 4. Welke indexen bestaan er?
--    Na 02 enkel die van Oracle zelf (voor PK en UNIQUE).
--    Na 05 zie je ook onze eigen indexen.
SELECT table_name, index_name, uniqueness
FROM   user_indexes
WHERE  table_name NOT LIKE 'STG\_%' ESCAPE '\'
ORDER  BY table_name;

-- 5. Welke kolommen zijn een IDENTITY-kolom?
--    Verwacht: gebruiker_id en storing_id, allebei ALWAYS. sequence_name
--    toont de sequence die Oracle er zelf voor maakte (ISEQ$$_...).
SELECT table_name, column_name, generation_type, sequence_name
FROM   user_tab_identity_cols
ORDER  BY table_name;

-- 6. Test: een gebruiker toevoegen zonder id
--    Verwacht: Oracle vult gebruiker_id zelf in.
INSERT INTO gebruiker (email, naam) VALUES ('test@voorbeeld.be', 'Testgebruiker');
SELECT gebruiker_id, email, aangemaakt_op FROM gebruiker;
ROLLBACK;

-- 7. Test: zelf een id meegeven -> MOET mislukken (GENERATED ALWAYS)
--    Verwacht: ORA-32795: cannot insert into a generated always identity column
INSERT INTO gebruiker (gebruiker_id, email) VALUES (999, 'zelf@voorbeeld.be');
ROLLBACK;

-- 8. Test: een storing zonder lijn en zonder halte -> MOET mislukken
--    Verwacht: ORA-02290: check constraint (MIVB.CK_STORING_DOEL) violated
INSERT INTO storing (omschrijving) VALUES ('Deze insert hoort te falen');
ROLLBACK;

-- 9. Test: de weekdagen van een dienst
--    Eerst een testdienst, dan weekdag 2 (woensdag): lukt.
--    Dan weekdag 7 -> MOET mislukken: enkel 0 (maandag) tot 6 (zondag).
--    Verwacht: ORA-02290: check constraint (MIVB.CK_DRD_WEEKDAG) violated
INSERT INTO dienstregeling (service_id, startdatum, einddatum)
VALUES ('TEST', DATE '2026-03-16', DATE '2026-04-12');
INSERT INTO dienstregeling_dag (service_id, weekdag) VALUES ('TEST', 2);
INSERT INTO dienstregeling_dag (service_id, weekdag) VALUES ('TEST', 7);
ROLLBACK;
