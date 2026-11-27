-- =====================================================================
-- 02_controle_model.sql
-- Uit te voeren als MIVB na 02 en 03, als script (F5)
--
-- Hier controleren we of het datamodel goed opgebouwd is. Dat doen we
-- via de data dictionary: de tabellen waarin Oracle zelf bijhoudt welke
-- tabellen, regels, indexen en sequences er bestaan (USER_TABLES,
-- USER_CONSTRAINTS, ...).
-- Op het einde testen we ook of de sequence en een regel echt werken.
-- =====================================================================

-- 1. Welke tabellen bestaan er? (de staging-tabellen laten we weg)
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

-- 5. Bestaan de sequences, en zijn ze gekoppeld aan de id-kolommen?
--    In data_default moet je seq_....NEXTVAL zien staan.
SELECT sequence_name, last_number, cache_size FROM user_sequences ORDER BY sequence_name;

SELECT table_name, column_name, data_default
FROM   user_tab_columns
WHERE  column_name IN ('GEBRUIKER_ID', 'STORING_ID', 'LOG_ID')
AND    table_name IN ('GEBRUIKER', 'STORING', 'STORING_LOG');

-- 6. Test: een gebruiker toevoegen zonder id
--    De sequence moet het id vanzelf invullen.
--    ROLLBACK op het einde: de testrij willen we niet bewaren.
INSERT INTO gebruiker (email, naam) VALUES ('test@voorbeeld.be', 'Testgebruiker');
SELECT gebruiker_id, email, aangemaakt_op FROM gebruiker;
ROLLBACK;

-- 7. Test: een storing zonder lijn en zonder halte
--    Dit MOET mislukken: een storing gaat altijd over een lijn of halte.
--    Verwachte fout: ORA-02290: check constraint (MIVB.CK_STORING_DOEL) violated
INSERT INTO storing (omschrijving) VALUES ('Deze insert hoort te falen');
ROLLBACK;
