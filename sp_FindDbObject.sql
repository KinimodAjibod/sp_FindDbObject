SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;
GO

/*
    sp_FindDbObject
    Version 2.0.0
    Copyright 2024 Dominik Dobija. Modernized for SQL Server 2017 and later.

    Finds database objects, columns, module text, SQL Agent jobs, and principals.
    Minimum engine: SQL Server 2017 (major version 14).
    Install this procedure in a database whose compatibility level is 130 or higher
    (140 matches SQL Server 2017). master on SQL Server 2017 is already 140.
    Catalog queries avoid compatibility-gated functions so older databases can still
    be searched from a 2017 engine.

    The database that contains this procedure is not changed, and neither are
    NOCOUNT or XACT_ABORT. tempdb is never searched.

    Parameters
    ----------
    @search_text               Literal substring. NULL or N'' means no name filter.
                               %, _, [, and \ are matched literally.
                               Deprecated alias: @search_value.
                               With no @search_method, no @search_text, and no
                               type filter, the procedure raises an error instead
                               of listing every object.
    @search_method             Methods to search. NULL lets a type filter choose
                               the scope. Separators: comma or semicolon.
                               Deprecated alias: @search_metod. The new name wins
                               when both are passed.
    @search_object_type        Object type filter. Codes (U, V, P, FN, ...) or
                               names (table, view, procedure, function, trigger,
                               index). Deprecated alias: @search_object_data_type.
    @search_data_type          Data type of columns, routine parameters, and
                               return values. Examples: int, integer, smallmoney,
                               nvarchar(50), nvarchar(max), decimal(10,2),
                               datetime2(3), or a user-defined type name.
                               Deprecated alias: @search_column_data_type.
    @database_list             Database list. NULL searches every online database
                               except tempdb. Brackets are accepted.
                               Deprecated alias: @search_database.
    @help                      1 returns one help result set and does not search.
    @include_system            1 includes shipped objects, fixed roles, and system
                               schemas. Default 0. An explicit name search can still
                               match a system object.

    Methods
    -------
    all          Every method below.
    object       Tables, views, procedures, functions, triggers, synonyms,
                 sequences, types, constraints, schemas, indexes, statistics,
                 XML schema collections, assemblies, partitions, full-text
                 catalogs and indexes, Service Broker objects, plan guides,
                 and module / check / default text. This is the default category.
    column       Columns of tables, views, table types, and table functions.
    job          SQL Agent jobs (msdb). Not limited by @search_database.
    user         Database principals, and server principals when the search is
                 not limited to databases other than master.
    permission   Permissions. Included for matching principals when method is user.
    schema, index, statistic, type, constraint, trigger, xml_schema, assembly,
    partition, fulltext, broker
                 Search only that category (object already includes these).

    Result (one result set)
    -----------------------
    result_kind, database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, parent_kind, detail, match_on, definition

    result_kind is a short stable key for the row:
    TABLE, VIEW, PROCEDURE, FUNCTION, TRIGGER, SYNONYM, SEQUENCE, TYPE, SCHEMA,
    INDEX, CONSTRAINT, STATISTIC, XML_SCHEMA, ASSEMBLY, PARTITION, FULLTEXT,
    BROKER, PLAN_GUIDE, RULE, COLUMN, PARAMETER, JOB, USER, ROLE, PERMISSION.
    parent_kind uses that same vocabulary for the owner of a column, parameter,
    index, constraint, statistic, or DML trigger. A table-type column is
    result_kind COLUMN, type_code TABLE_TYPE_COLUMN, parent_kind TYPE.
    A parameter is result_kind PARAMETER and type_code INPUT_PARAMETER,
    OUTPUT_PARAMETER, or RETURN_VALUE.
    type_code is otherwise the specific code (USER_TABLE, CHECK_CONSTRAINT, SQL_USER).

    match_on is name, definition, data_type, catalog, command, step_name,
    securable, or permission.
    Server principals and server DDL triggers use a NULL database_name.
    Jobs use database_name msdb.
    Caller needs VIEW DEFINITION to match text inside module bodies.

    Breaking changes from 1.x
    -------------------------
    One result set instead of a different shape per method.
    @search_data_type is honored for columns, parameters, and return values,
    including length, precision, and scale. Old parameter names still work.
    Search text is a literal substring.
    Shipped objects are omitted unless @include_system = 1 or the name matches.
    Unknown methods and object types raise an error.
    @help = 1 works even when the method argument is NULL.

    Examples
    --------
    EXEC dbo.sp_FindDbObject
        @search_text = N'Customer',
        @database_list = N'AdventureWorks';

    EXEC dbo.sp_FindDbObject
        @search_data_type = N'smallmoney';

    EXEC dbo.sp_FindDbObject
        @search_method = N'column',
        @search_data_type = N'nvarchar(50);decimal(10,2)',
        @database_list = N'AdventureWorks';

    EXEC dbo.sp_FindDbObject
        @search_method = N'object',
        @search_object_type = N'view,procedure,trigger',
        @search_text = N'Order';

    EXEC dbo.sp_FindDbObject @help = 1;
*/

CREATE OR ALTER PROCEDURE dbo.sp_FindDbObject
    @search_text nvarchar(2000) = NULL,                  -- literal substring; NULL or N'' means no name filter
    @search_method varchar(400) = NULL,                  -- methods; NULL lets a type filter choose the scope
    @search_object_type varchar(400) = NULL,             -- object type filter (codes or names)
    @search_data_type varchar(400) = NULL,               -- data type of columns, parameters, and return values
    @database_list nvarchar(4000) = NULL,                -- database list; NULL = all online databases except tempdb
    @help bit = 0,                                       -- 1 = return help and do not search
    @include_system bit = 0,                             -- 1 = include shipped objects and fixed principals
    @search_value nvarchar(2000) = NULL,                 -- deprecated alias of @search_text
    @search_metod varchar(400) = NULL,                   -- deprecated alias of @search_method
    @search_object_data_type varchar(400) = NULL,        -- deprecated alias of @search_object_type
    @search_column_data_type varchar(400) = NULL,        -- deprecated alias of @search_data_type
    @search_database nvarchar(4000) = NULL               -- deprecated alias of @database_list
AS
BEGIN
    DECLARE @prev_nocount bit = CASE WHEN (@@OPTIONS & 512) = 512 THEN 1 ELSE 0 END;
    DECLARE @prev_xact bit = CASE WHEN (@@OPTIONS & 16384) = 16384 THEN 1 ELSE 0 END;
    DECLARE @caller_db sysname = DB_NAME();
    DECLARE @caller_db_id int = DB_ID();
    DECLARE @restore_sql nvarchar(400) = N'USE ' + QUOTENAME(DB_NAME());
    DECLARE @category nvarchar(200) = NULL;
    DECLARE @err nvarchar(2048);

    SET NOCOUNT ON;

    /* New names win. Old names remain so existing calls keep working. */
    IF @search_text IS NULL
        SET @search_text = @search_value;
    IF @search_method IS NULL
        SET @search_method = @search_metod;
    IF @search_object_type IS NULL
        SET @search_object_type = @search_object_data_type;
    IF @search_data_type IS NULL
        SET @search_data_type = @search_column_data_type;
    IF @database_list IS NULL
        SET @database_list = @search_database;

    DECLARE @display TABLE (
        raw_code nvarchar(60) NOT NULL PRIMARY KEY,
        stable nvarchar(60) NOT NULL,
        friendly nvarchar(128) NOT NULL
    );

    DECLARE @token_map TABLE (
        token nvarchar(128) NOT NULL,
        raw_code nvarchar(60) NOT NULL,
        PRIMARY KEY (token, raw_code)
    );

    INSERT INTO @display (raw_code, stable, friendly)
    VALUES
        (N'U', N'USER_TABLE', N'User table'),
        (N'V', N'VIEW', N'View'),
        (N'P', N'SQL_STORED_PROCEDURE', N'Stored procedure'),
        (N'PC', N'CLR_STORED_PROCEDURE', N'CLR stored procedure'),
        (N'FN', N'SQL_SCALAR_FUNCTION', N'Scalar function'),
        (N'IF', N'SQL_INLINE_TABLE_VALUED_FUNCTION', N'Inline table-valued function'),
        (N'TF', N'SQL_TABLE_VALUED_FUNCTION', N'Multi-statement table-valued function'),
        (N'FS', N'CLR_SCALAR_FUNCTION', N'CLR scalar function'),
        (N'FT', N'CLR_TABLE_VALUED_FUNCTION', N'CLR table-valued function'),
        (N'AF', N'AGGREGATE_FUNCTION', N'CLR aggregate function'),
        (N'TR', N'SQL_TRIGGER', N'DML trigger'),
        (N'TA', N'CLR_TRIGGER', N'CLR DML trigger'),
        (N'SN', N'SYNONYM', N'Synonym'),
        (N'SO', N'SEQUENCE_OBJECT', N'Sequence'),
        (N'TT', N'TABLE_TYPE', N'Table type'),
        (N'PK', N'PRIMARY_KEY_CONSTRAINT', N'Primary key'),
        (N'F', N'FOREIGN_KEY_CONSTRAINT', N'Foreign key'),
        (N'UQ', N'UNIQUE_CONSTRAINT', N'Unique constraint'),
        (N'C', N'CHECK_CONSTRAINT', N'Check constraint'),
        (N'D', N'DEFAULT_CONSTRAINT', N'Default constraint'),
        (N'EC', N'EDGE_CONSTRAINT', N'Edge constraint'),
        (N'ET', N'EXTERNAL_TABLE', N'External table'),
        (N'SQ', N'SERVICE_QUEUE', N'Service Broker queue'),
        (N'PG', N'PLAN_GUIDE', N'Plan guide'),
        (N'R', N'RULE', N'Rule'),
        (N'RF', N'REPLICATION_FILTER_PROCEDURE', N'Replication filter procedure'),
        (N'X', N'EXTENDED_STORED_PROCEDURE', N'Extended stored procedure'),
        (N'IT', N'INTERNAL_TABLE', N'Internal table'),
        (N'S', N'SYSTEM_TABLE', N'System table'),
        (N'ST', N'STATS_TREE', N'Statistics tree'),
        (N'SCHEMA', N'SCHEMA', N'Schema'),
        (N'INDEX', N'INDEX', N'Index'),
        (N'STATISTIC', N'STATISTIC', N'Statistic'),
        (N'ALIAS', N'ALIAS_TYPE', N'Alias type'),
        (N'XML_SCHEMA', N'XML_SCHEMA_COLLECTION', N'XML schema collection'),
        (N'ASSEMBLY', N'ASSEMBLY', N'Assembly'),
        (N'PARTITION_FUNCTION', N'PARTITION_FUNCTION', N'Partition function'),
        (N'PARTITION_SCHEME', N'PARTITION_SCHEME', N'Partition scheme'),
        (N'FULLTEXT_CATALOG', N'FULLTEXT_CATALOG', N'Full-text catalog'),
        (N'FULLTEXT_INDEX', N'FULLTEXT_INDEX', N'Full-text index'),
        (N'MESSAGE_TYPE', N'MESSAGE_TYPE', N'Service Broker message type'),
        (N'CONTRACT', N'SERVICE_CONTRACT', N'Service Broker contract'),
        (N'SERVICE', N'SERVICE', N'Service Broker service'),
        (N'ROUTE', N'ROUTE', N'Service Broker route'),
        (N'DDL_TRIGGER', N'DATABASE_DDL_TRIGGER', N'Database DDL trigger'),
        (N'SERVER_TRIGGER', N'SERVER_DDL_TRIGGER', N'Server DDL trigger');

    INSERT INTO @token_map (token, raw_code)
    VALUES
        (N'U', N'U'), (N'TABLE', N'U'), (N'TABLES', N'U'), (N'USER_TABLE', N'U'),
        (N'V', N'V'), (N'VIEW', N'V'), (N'VIEWS', N'V'),
        (N'P', N'P'), (N'PROC', N'P'), (N'PROCS', N'P'), (N'PROCEDURE', N'P'), (N'PROCEDURES', N'P'),
        (N'STORED_PROCEDURE', N'P'), (N'SQL_STORED_PROCEDURE', N'P'),
        (N'PC', N'PC'), (N'CLR_PROCEDURE', N'PC'), (N'CLR_STORED_PROCEDURE', N'PC'),
        (N'FN', N'FN'), (N'SCALAR_FUNCTION', N'FN'), (N'SQL_SCALAR_FUNCTION', N'FN'),
        (N'IF', N'IF'), (N'INLINE_FUNCTION', N'IF'), (N'ITVF', N'IF'),
        (N'INLINE_TABLE_VALUED_FUNCTION', N'IF'), (N'SQL_INLINE_TABLE_VALUED_FUNCTION', N'IF'),
        (N'TF', N'TF'), (N'TABLE_FUNCTION', N'TF'), (N'TVF', N'TF'),
        (N'TABLE_VALUED_FUNCTION', N'TF'), (N'SQL_TABLE_VALUED_FUNCTION', N'TF'),
        (N'FS', N'FS'), (N'CLR_SCALAR_FUNCTION', N'FS'),
        (N'FT', N'FT'), (N'CLR_TABLE_FUNCTION', N'FT'), (N'CLR_TABLE_VALUED_FUNCTION', N'FT'),
        (N'AF', N'AF'), (N'AGGREGATE', N'AF'), (N'AGGREGATE_FUNCTION', N'AF'), (N'CLR_AGGREGATE', N'AF'),
        (N'FUNCTION', N'FN'), (N'FUNCTION', N'IF'), (N'FUNCTION', N'TF'),
        (N'FUNCTION', N'FS'), (N'FUNCTION', N'FT'), (N'FUNCTION', N'AF'),
        (N'FUNCTIONS', N'FN'), (N'FUNCTIONS', N'IF'), (N'FUNCTIONS', N'TF'),
        (N'FUNCTIONS', N'FS'), (N'FUNCTIONS', N'FT'), (N'FUNCTIONS', N'AF'),
        (N'TR', N'TR'), (N'SQL_TRIGGER', N'TR'),
        (N'TA', N'TA'), (N'CLR_TRIGGER', N'TA'),
        (N'DML_TRIGGER', N'TR'), (N'DML_TRIGGER', N'TA'),
        (N'DML_TRIGGERS', N'TR'), (N'DML_TRIGGERS', N'TA'),
        (N'TRIGGER', N'TR'), (N'TRIGGER', N'TA'), (N'TRIGGER', N'DDL_TRIGGER'), (N'TRIGGER', N'SERVER_TRIGGER'),
        (N'TRIGGERS', N'TR'), (N'TRIGGERS', N'TA'), (N'TRIGGERS', N'DDL_TRIGGER'), (N'TRIGGERS', N'SERVER_TRIGGER'),
        (N'DDL_TRIGGER', N'DDL_TRIGGER'), (N'DDL_TRIGGERS', N'DDL_TRIGGER'),
        (N'DATABASE_TRIGGER', N'DDL_TRIGGER'), (N'DATABASE_DDL_TRIGGER', N'DDL_TRIGGER'),
        (N'SERVER_TRIGGER', N'SERVER_TRIGGER'), (N'SERVER_TRIGGERS', N'SERVER_TRIGGER'),
        (N'SERVER_DDL_TRIGGER', N'SERVER_TRIGGER'),
        (N'SN', N'SN'), (N'SYNONYM', N'SN'), (N'SYNONYMS', N'SN'),
        (N'SO', N'SO'), (N'SEQUENCE', N'SO'), (N'SEQUENCES', N'SO'), (N'SEQUENCE_OBJECT', N'SO'),
        (N'TT', N'TT'), (N'TABLE_TYPE', N'TT'), (N'TABLE_TYPES', N'TT'), (N'TYPE_TABLE', N'TT'),
        (N'ALIAS', N'ALIAS'), (N'ALIAS_TYPE', N'ALIAS'), (N'USER_DEFINED_TYPE', N'ALIAS'), (N'UDT', N'ALIAS'),
        (N'TYPE', N'ALIAS'), (N'TYPE', N'TT'), (N'TYPES', N'ALIAS'), (N'TYPES', N'TT'),
        (N'PK', N'PK'), (N'PRIMARY_KEY', N'PK'), (N'PRIMARY_KEY_CONSTRAINT', N'PK'),
        (N'F', N'F'), (N'FK', N'F'), (N'FOREIGN_KEY', N'F'), (N'FOREIGN_KEY_CONSTRAINT', N'F'),
        (N'UQ', N'UQ'), (N'UNIQUE', N'UQ'), (N'UNIQUE_CONSTRAINT', N'UQ'),
        (N'C', N'C'), (N'CHECK', N'C'), (N'CHECK_CONSTRAINT', N'C'),
        (N'D', N'D'), (N'DEFAULT', N'D'), (N'DEFAULT_CONSTRAINT', N'D'),
        (N'EC', N'EC'), (N'EDGE_CONSTRAINT', N'EC'),
        (N'ET', N'ET'), (N'EXTERNAL_TABLE', N'ET'),
        (N'SQ', N'SQ'), (N'QUEUE', N'SQ'), (N'QUEUES', N'SQ'), (N'SERVICE_QUEUE', N'SQ'),
        (N'PG', N'PG'), (N'PLAN_GUIDE', N'PG'), (N'PLAN_GUIDES', N'PG'),
        (N'R', N'R'), (N'RULE', N'R'), (N'RULES', N'R'),
        (N'RF', N'RF'), (N'REPLICATION_FILTER_PROCEDURE', N'RF'),
        (N'X', N'X'), (N'EXTENDED_STORED_PROCEDURE', N'X'), (N'XPROC', N'X'),
        (N'IT', N'IT'), (N'INTERNAL_TABLE', N'IT'),
        (N'S', N'S'), (N'SYSTEM_TABLE', N'S'),
        (N'ST', N'ST'), (N'STATS_TREE', N'ST'),
        (N'CONSTRAINT', N'C'), (N'CONSTRAINT', N'D'), (N'CONSTRAINT', N'F'),
        (N'CONSTRAINT', N'PK'), (N'CONSTRAINT', N'UQ'), (N'CONSTRAINT', N'EC'),
        (N'CONSTRAINTS', N'C'), (N'CONSTRAINTS', N'D'), (N'CONSTRAINTS', N'F'),
        (N'CONSTRAINTS', N'PK'), (N'CONSTRAINTS', N'UQ'), (N'CONSTRAINTS', N'EC'),
        (N'SCHEMA', N'SCHEMA'), (N'SCHEMAS', N'SCHEMA'),
        (N'INDEX', N'INDEX'), (N'INDEXES', N'INDEX'), (N'INDICES', N'INDEX'),
        (N'STATISTIC', N'STATISTIC'), (N'STATISTICS', N'STATISTIC'), (N'STATS', N'STATISTIC'),
        (N'XML_SCHEMA', N'XML_SCHEMA'), (N'XML_SCHEMA_COLLECTION', N'XML_SCHEMA'), (N'XSD', N'XML_SCHEMA'),
        (N'ASSEMBLY', N'ASSEMBLY'), (N'ASSEMBLIES', N'ASSEMBLY'),
        (N'PARTITION_FUNCTION', N'PARTITION_FUNCTION'),
        (N'PARTITION_SCHEME', N'PARTITION_SCHEME'), (N'PARTITION_SCHEMA', N'PARTITION_SCHEME'),
        (N'PARTITION', N'PARTITION_FUNCTION'), (N'PARTITION', N'PARTITION_SCHEME'),
        (N'PARTITIONS', N'PARTITION_FUNCTION'), (N'PARTITIONS', N'PARTITION_SCHEME'),
        (N'FULLTEXT_CATALOG', N'FULLTEXT_CATALOG'), (N'FULL_TEXT_CATALOG', N'FULLTEXT_CATALOG'),
        (N'FULLTEXT_INDEX', N'FULLTEXT_INDEX'), (N'FULL_TEXT_INDEX', N'FULLTEXT_INDEX'),
        (N'FULLTEXT', N'FULLTEXT_CATALOG'), (N'FULLTEXT', N'FULLTEXT_INDEX'),
        (N'FULL_TEXT', N'FULLTEXT_CATALOG'), (N'FULL_TEXT', N'FULLTEXT_INDEX'),
        (N'MESSAGE_TYPE', N'MESSAGE_TYPE'), (N'MESSAGE_TYPES', N'MESSAGE_TYPE'),
        (N'CONTRACT', N'CONTRACT'), (N'CONTRACTS', N'CONTRACT'), (N'SERVICE_CONTRACT', N'CONTRACT'),
        (N'SERVICE', N'SERVICE'), (N'SERVICES', N'SERVICE'),
        (N'ROUTE', N'ROUTE'), (N'ROUTES', N'ROUTE'),
        (N'BROKER', N'MESSAGE_TYPE'), (N'BROKER', N'CONTRACT'), (N'BROKER', N'SERVICE'),
        (N'BROKER', N'ROUTE'), (N'BROKER', N'SQ'),
        (N'SERVICE_BROKER', N'MESSAGE_TYPE'), (N'SERVICE_BROKER', N'CONTRACT'),
        (N'SERVICE_BROKER', N'SERVICE'), (N'SERVICE_BROKER', N'ROUTE'), (N'SERVICE_BROKER', N'SQ');

    IF EXISTS (
        SELECT 1
        FROM @token_map AS map_row
        WHERE NOT EXISTS (
            SELECT 1
            FROM @display AS known
            WHERE known.raw_code = map_row.raw_code
        )
    )
    BEGIN
        IF @prev_nocount = 0
            SET NOCOUNT OFF;

        THROW 50099, N'Internal error: the object-type token map does not match the display list.', 1;
    END;

    IF ISNULL(@help, 0) = 1
    BEGIN
        SELECT
            section,
            item,
            description
        FROM (
            SELECT
                10 AS sort_key,
                N'Overview' AS section,
                N'sp_FindDbObject' AS item,
                N'Version 2.0.0. Searches SQL Server 2017 or later for objects, columns, module text, jobs, and principals. Install in a database at compatibility level 130 or higher.' AS description
            UNION ALL
            SELECT
                20,
                N'Breaking change',
                N'Result set',
                N'Version 1 returned a different result set per method. Version 2 returns one result set: database_name, schema_name, object_name, object_type, type_code, parent_schema, parent_name, detail, match_on, definition.'
            UNION ALL
            SELECT
                20,
                N'Breaking change',
                N'Search text',
                N'@search_value is a literal substring. Percent, underscore, bracket, and backslash are escaped. With no method and no type filter, NULL or an empty string raises an error instead of listing every object.'
            UNION ALL
            SELECT
                20,
                N'Breaking change',
                N'System objects',
                N'Shipped objects are omitted unless @include_system = 1 or the search text matches the name.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@search_text',
                N'nvarchar(2000) = NULL. Literal substring matched against names and, where noted, definitions. Deprecated alias: @search_value.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@search_method',
                N'varchar(400) = NULL. Preferred method list. When set, these methods are used exactly and a type filter that does not apply to them raises an error. When omitted, a column-type filter searches columns only and an object-type filter searches objects only.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@search_metod',
                N'Deprecated alias of @search_method. Ignored when @search_method is also passed.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@search_object_type',
                N'varchar(400) = NULL. Object type filter. Codes (U, V, P, FN, TR, ...) or names (table, view, function, trigger, index). Deprecated alias: @search_object_data_type.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@search_data_type',
                N'varchar(400) = NULL. Data type of columns, parameters, and return values, such as int, smallmoney, nvarchar(50), decimal(10,2), or a user-defined type. Passed alone, this returns those usages and nothing else. Deprecated alias: @search_column_data_type.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@database_list',
                N'nvarchar(4000) = NULL. Comma or semicolon separated database list. NULL searches every online database except tempdb. Deprecated alias: @search_database.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@include_system',
                N'bit = 0. Set to 1 to include shipped objects, fixed database roles, and the sys schema when no name filter is given.'
            UNION ALL
            SELECT
                30,
                N'Parameter',
                N'@help',
                N'bit = 0. Set to 1 to return this help result set. Other arguments are ignored, including a NULL method.'
            UNION ALL
            SELECT 40, N'Method', N'all', N'Every method.'
            UNION ALL
            SELECT 40, N'Method', N'object', N'Tables, code, constraints, indexes, types, broker objects, and module text. Default category.'
            UNION ALL
            SELECT 40, N'Method', N'column', N'Columns of tables, views, table types, and table-valued functions.'
            UNION ALL
            SELECT 40, N'Method', N'job', N'SQL Agent jobs and steps in msdb. Not limited by @database_list.'
            UNION ALL
            SELECT 40, N'Method', N'user', N'Database users, roles, and server principals (server principals follow the master / all-database rule).'
            UNION ALL
            SELECT 40, N'Method', N'permission', N'Grants and denies. The user method also returns permissions for matched principals.'
            UNION ALL
            SELECT 40, N'Method', N'schema', N'Schemas only.'
            UNION ALL
            SELECT 40, N'Method', N'index', N'Indexes only. Primary keys and unique constraints are returned as constraints.'
            UNION ALL
            SELECT 40, N'Method', N'statistic', N'User-created statistics that are not the shadow of an index.'
            UNION ALL
            SELECT 40, N'Method', N'type', N'Alias types and table types.'
            UNION ALL
            SELECT 40, N'Method', N'constraint', N'Primary key, unique, foreign key, check, default, and edge constraints.'
            UNION ALL
            SELECT 40, N'Method', N'trigger', N'DML triggers, database DDL triggers, and server DDL triggers.'
            UNION ALL
            SELECT 40, N'Method', N'xml_schema', N'XML schema collections.'
            UNION ALL
            SELECT 40, N'Method', N'assembly', N'CLR assemblies.'
            UNION ALL
            SELECT 40, N'Method', N'partition', N'Partition functions and schemes.'
            UNION ALL
            SELECT 40, N'Method', N'fulltext', N'Full-text catalogs and full-text indexes.'
            UNION ALL
            SELECT 40, N'Method', N'broker', N'Service Broker message types, contracts, queues, services, and routes.'
            UNION ALL
            SELECT
                50,
                N'Object type',
                known.stable,
                known.friendly + N' (' + known.raw_code + N')'
            FROM @display AS known
            UNION ALL
            SELECT 55, N'Result kind', N'TABLE', N'User, system, external, and internal tables.'
            UNION ALL
            SELECT 55, N'Result kind', N'VIEW', N'Views.'
            UNION ALL
            SELECT 55, N'Result kind', N'PROCEDURE', N'SQL, CLR, extended, and replication-filter procedures.'
            UNION ALL
            SELECT 55, N'Result kind', N'FUNCTION', N'Scalar, inline, multi-statement, CLR, and aggregate functions.'
            UNION ALL
            SELECT 55, N'Result kind', N'TRIGGER', N'DML triggers, database DDL triggers, and server DDL triggers.'
            UNION ALL
            SELECT 55, N'Result kind', N'SYNONYM', N'Synonyms.'
            UNION ALL
            SELECT 55, N'Result kind', N'SEQUENCE', N'Sequences.'
            UNION ALL
            SELECT 55, N'Result kind', N'TYPE', N'Alias types and table types.'
            UNION ALL
            SELECT 55, N'Result kind', N'SCHEMA', N'Schemas.'
            UNION ALL
            SELECT 55, N'Result kind', N'INDEX', N'Indexes, including columnstore, XML, spatial, and hash indexes.'
            UNION ALL
            SELECT 55, N'Result kind', N'CONSTRAINT', N'Primary key, unique, foreign key, check, default, and edge constraints.'
            UNION ALL
            SELECT 55, N'Result kind', N'STATISTIC', N'Statistics.'
            UNION ALL
            SELECT 55, N'Result kind', N'XML_SCHEMA', N'XML schema collections.'
            UNION ALL
            SELECT 55, N'Result kind', N'ASSEMBLY', N'CLR assemblies.'
            UNION ALL
            SELECT 55, N'Result kind', N'PARTITION', N'Partition functions and partition schemes.'
            UNION ALL
            SELECT 55, N'Result kind', N'FULLTEXT', N'Full-text catalogs and full-text indexes.'
            UNION ALL
            SELECT 55, N'Result kind', N'BROKER', N'Service Broker message types, contracts, queues, services, and routes.'
            UNION ALL
            SELECT 55, N'Result kind', N'PLAN_GUIDE', N'Plan guides.'
            UNION ALL
            SELECT 55, N'Result kind', N'RULE', N'Legacy rules.'
            UNION ALL
            SELECT 55, N'Result kind', N'COLUMN', N'Columns. type_code tells the owner: TABLE_COLUMN, VIEW_COLUMN, TABLE_TYPE_COLUMN, or FUNCTION_COLUMN. parent_kind repeats that owner.'
            UNION ALL
            SELECT 55, N'Result kind', N'PARAMETER', N'Routine parameters and return values. type_code is INPUT_PARAMETER, OUTPUT_PARAMETER, or RETURN_VALUE.'
            UNION ALL
            SELECT 55, N'Result kind', N'JOB', N'SQL Agent jobs.'
            UNION ALL
            SELECT 55, N'Result kind', N'USER', N'Database users, Windows groups, and server logins.'
            UNION ALL
            SELECT 55, N'Result kind', N'ROLE', N'Database roles, application roles, and server roles.'
            UNION ALL
            SELECT 55, N'Result kind', N'PERMISSION', N'Grants and denies.'
            UNION ALL
            SELECT 60, N'Result column', N'result_kind', N'First column. Stable row category: TABLE, VIEW, PROCEDURE, FUNCTION, COLUMN, JOB, USER, ROLE, PERMISSION, INDEX, CONSTRAINT, and the other kinds listed above.'
            UNION ALL
            SELECT 60, N'Result column', N'database_name', N'Database that owns the object. NULL for server principals and server DDL triggers. msdb for Agent jobs.'
            UNION ALL
            SELECT 60, N'Result column', N'schema_name', N'Schema of the object or of the parent, when the object is schema-scoped.'
            UNION ALL
            SELECT 60, N'Result column', N'object_name', N'Name that matched, or the principal name on a permission row.'
            UNION ALL
            SELECT 60, N'Result column', N'object_type', N'Short description such as User table, Stored procedure, or Nonclustered index.'
            UNION ALL
            SELECT 60, N'Result column', N'type_code', N'Stable code such as USER_TABLE, SQL_STORED_PROCEDURE, INDEX, COLUMN, or JOB.'
            UNION ALL
            SELECT 60, N'Result column', N'parent_schema', N'Schema of the parent object (table of a column, index, constraint, or DML trigger).'
            UNION ALL
            SELECT 60, N'Result column', N'parent_name', N'Parent object, job step, or securable.'
            UNION ALL
            SELECT 60, N'Result column', N'parent_kind', N'Owner category, using the same words as result_kind. A table-type column has parent_kind TYPE. A parameter has parent_kind PROCEDURE or FUNCTION.'
            UNION ALL
            SELECT 60, N'Result column', N'detail', N'Type signature, key list, permission, or other short context.'
            UNION ALL
            SELECT 60, N'Result column', N'match_on', N'Why the row was returned: name, definition, data_type, catalog, command, step_name, securable, or permission.'
            UNION ALL
            SELECT 60, N'Result column', N'definition', N'Module body, check or default expression, computed column expression, plan-guide hint, or job command.'
            UNION ALL
            SELECT 70, N'Example', N'Name search', N'EXEC dbo.sp_FindDbObject @search_text = N''Customer'', @database_list = N''AdventureWorks'';'
            UNION ALL
            SELECT 70, N'Example', N'Data type only', N'EXEC dbo.sp_FindDbObject @search_data_type = N''smallmoney'';'
            UNION ALL
            SELECT 70, N'Example', N'Data types', N'EXEC dbo.sp_FindDbObject @search_data_type = N''nvarchar(50);decimal(10,2)'', @database_list = N''AdventureWorks'';'
            UNION ALL
            SELECT 80, N'Note', N'Default scope', N'Omitting @search_method does not list every object when a type filter is set. @search_data_type returns columns, parameters, and return values of that type. @search_object_type returns those objects. @search_text alone searches objects, jobs, and columns. No text and no type filter raises an error.'
            UNION ALL
            SELECT 80, N'Note', N'Deprecated names', N'@search_value, @search_metod, @search_object_data_type, @search_column_data_type, and @search_database still work. The current name wins when both are passed.'
            UNION ALL
            SELECT 70, N'Example', N'Object types', N'EXEC dbo.sp_FindDbObject @search_method = N''object'', @search_object_type = N''view,procedure,trigger'', @search_text = N''Order'';'
            UNION ALL
            SELECT 70, N'Example', N'Help', N'EXEC dbo.sp_FindDbObject @help = 1;'
            UNION ALL
            SELECT 80, N'Note', N'Jobs', N'Agent jobs are searched whenever the job method is requested, even if @database_list does not include msdb.'
            UNION ALL
            SELECT 80, N'Note', N'Server objects', N'Server DDL triggers and server principals are included when @database_list is NULL or the list includes master.'
            UNION ALL
            SELECT 80, N'Note', N'Definitions', N'Matching module text requires VIEW DEFINITION on that module. The match_on value is definition when the name itself did not match.'
        ) AS help_rows
        ORDER BY
            sort_key,
            section,
            item;

        IF @prev_nocount = 0
            SET NOCOUNT OFF;

        RETURN;
    END;

    SET XACT_ABORT ON;

    BEGIN TRY
        DECLARE @major int = TRY_CAST(SERVERPROPERTY(N'ProductMajorVersion') AS int);
        DECLARE @engine int = TRY_CAST(SERVERPROPERTY(N'EngineEdition') AS int);

        IF @major IS NOT NULL
           AND @major < 14
           AND ISNULL(@engine, 0) NOT IN (5, 8)
            THROW 50000, N'sp_FindDbObject requires SQL Server 2017 (engine 14) or later.', 1;

        IF @include_system IS NULL
            SET @include_system = 0;

        DECLARE @methods nvarchar(400) = NULL;
        DECLARE @method_explicit bit = CASE WHEN @search_method IS NOT NULL THEN 1 ELSE 0 END;

        IF @method_explicit = 1
            SET @methods = REPLACE(REPLACE(REPLACE(REPLACE(CONVERT(nvarchar(400), @search_method), CHAR(13), N''), CHAR(10), N''), CHAR(9), N''), N',', N';');

        DECLARE @method_token TABLE (
            token nvarchar(128) NOT NULL PRIMARY KEY
        );

        DECLARE @has_name bit = CASE
            WHEN @search_text IS NOT NULL AND @search_text <> N'' THEN 1
            ELSE 0
        END;
        DECLARE @has_data_type bit = CASE
            WHEN @search_data_type IS NOT NULL
             AND LTRIM(RTRIM(REPLACE(REPLACE(CONVERT(nvarchar(400), @search_data_type), CHAR(13), N''), CHAR(10), N''))) <> N''
            THEN 1 ELSE 0
        END;
        DECLARE @has_obj_filter bit = CASE
            WHEN @search_object_type IS NOT NULL
             AND LTRIM(RTRIM(REPLACE(REPLACE(CONVERT(nvarchar(400), @search_object_type), CHAR(13), N''), CHAR(10), N''))) <> N''
            THEN 1 ELSE 0
        END;

        IF @method_explicit = 0
        BEGIN
            IF @has_obj_filter = 1 AND @has_name = 0 AND @has_data_type = 0
                SET @methods = N'object';
            ELSE IF @has_obj_filter = 1 AND @has_name = 1 AND @has_data_type = 0
                SET @methods = N'object';
            ELSE IF @has_obj_filter = 1
                SET @methods = N'object';
            ELSE IF @has_data_type = 1
                SET @methods = N'';
            ELSE IF @has_name = 1
                SET @methods = N'object;job;column';
            ELSE
                THROW 50011, N'Pass @search_text, @search_data_type, or @search_object_type. A call with none of those lists every object. Pass @search_method to list one category, or @help = 1.', 1;
        END;

        INSERT INTO @method_token (token)
        SELECT DISTINCT UPPER(LTRIM(RTRIM(split.value)))
        FROM STRING_SPLIT(@methods, N';') AS split
        WHERE @methods IS NOT NULL
          AND LTRIM(RTRIM(split.value)) <> N'';

        UPDATE @method_token
        SET token = REPLACE(REPLACE(token, N'-', N'_'), N' ', N'_');

        UPDATE @method_token
        SET token = CASE token
            WHEN N'OBJECTS' THEN N'OBJECT'
            WHEN N'COLUMNS' THEN N'COLUMN'
            WHEN N'JOBS' THEN N'JOB'
            WHEN N'USERS' THEN N'USER'
            WHEN N'PERMISSIONS' THEN N'PERMISSION'
            WHEN N'SCHEMAS' THEN N'SCHEMA'
            WHEN N'INDEXES' THEN N'INDEX'
            WHEN N'INDICES' THEN N'INDEX'
            WHEN N'STATISTICS' THEN N'STATISTIC'
            WHEN N'STATS' THEN N'STATISTIC'
            WHEN N'TYPES' THEN N'TYPE'
            WHEN N'CONSTRAINTS' THEN N'CONSTRAINT'
            WHEN N'TRIGGERS' THEN N'TRIGGER'
            WHEN N'ASSEMBLIES' THEN N'ASSEMBLY'
            WHEN N'PARTITIONS' THEN N'PARTITION'
            WHEN N'FULL_TEXT' THEN N'FULLTEXT'
            WHEN N'SERVICE_BROKER' THEN N'BROKER'
            WHEN N'XML' THEN N'XML_SCHEMA'
            ELSE token
        END;

        DECLARE @bad nvarchar(128);

        SELECT TOP (1) @bad = token
        FROM @method_token
        WHERE token NOT IN (
            N'ALL', N'OBJECT', N'COLUMN', N'JOB', N'USER', N'PERMISSION',
            N'SCHEMA', N'INDEX', N'STATISTIC', N'TYPE', N'CONSTRAINT', N'TRIGGER',
            N'XML_SCHEMA', N'ASSEMBLY', N'PARTITION', N'FULLTEXT', N'BROKER'
        );

        IF @bad IS NOT NULL
        BEGIN
            IF EXISTS (SELECT 1 FROM @token_map WHERE token = @bad)
                SET @err = N'"' + @bad + N'" is an object type, not a search method. Pass it in @search_object_type. Valid methods: all, object, column, job, user, permission, schema, index, statistic, type, constraint, trigger, xml_schema, assembly, partition, fulltext, broker.';
            ELSE
                SET @err = N'Unknown search method "' + @bad + N'". Valid methods: all, object, column, job, user, permission, schema, index, statistic, type, constraint, trigger, xml_schema, assembly, partition, fulltext, broker.';

            THROW 50001, @err, 1;
        END;

        IF @method_explicit = 1 AND NOT EXISTS (SELECT 1 FROM @method_token)
            THROW 50001, N'A search method is required. Valid methods: all, object, column, job, user, permission, schema, index, statistic, type, constraint, trigger, xml_schema, assembly, partition, fulltext, broker.', 1;

        DECLARE @m_object bit = 0;
        DECLARE @m_column bit = 0;
        DECLARE @m_job bit = 0;
        DECLARE @m_user bit = 0;
        DECLARE @m_permission bit = 0;
        DECLARE @m_schema bit = 0;
        DECLARE @m_index bit = 0;
        DECLARE @m_statistic bit = 0;
        DECLARE @m_type bit = 0;
        DECLARE @m_constraint bit = 0;
        DECLARE @m_trigger bit = 0;
        DECLARE @m_xml bit = 0;
        DECLARE @m_assembly bit = 0;
        DECLARE @m_partition bit = 0;
        DECLARE @m_fulltext bit = 0;
        DECLARE @m_broker bit = 0;
        DECLARE @saw_all bit = CASE WHEN EXISTS (SELECT 1 FROM @method_token WHERE token = N'ALL') THEN 1 ELSE 0 END;

        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'OBJECT') SET @m_object = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'COLUMN') SET @m_column = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'JOB') SET @m_job = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'USER') SET @m_user = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'PERMISSION') SET @m_permission = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'SCHEMA') SET @m_schema = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'INDEX') SET @m_index = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'STATISTIC') SET @m_statistic = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'TYPE') SET @m_type = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'CONSTRAINT') SET @m_constraint = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'TRIGGER') SET @m_trigger = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'XML_SCHEMA') SET @m_xml = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'ASSEMBLY') SET @m_assembly = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'PARTITION') SET @m_partition = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'FULLTEXT') SET @m_fulltext = 1;
        IF @saw_all = 1 OR EXISTS (SELECT 1 FROM @method_token WHERE token = N'BROKER') SET @m_broker = 1;

        DECLARE @broad bit = @m_object;

        CREATE TABLE #fdo_want (
            type_code nvarchar(60) NOT NULL PRIMARY KEY
        );

        IF @search_object_type IS NOT NULL
        BEGIN
            DECLARE @type_list nvarchar(400) = CONVERT(nvarchar(400), @search_object_type);
            SET @type_list = REPLACE(REPLACE(REPLACE(REPLACE(@type_list, CHAR(13), N';'), CHAR(10), N';'), CHAR(9), N''), N',', N';');

            DECLARE @type_token TABLE (
                token nvarchar(128) NOT NULL PRIMARY KEY
            );

            INSERT INTO @type_token (token)
            SELECT DISTINCT REPLACE(REPLACE(UPPER(LTRIM(RTRIM(split.value))), N'-', N'_'), N' ', N'_')
            FROM STRING_SPLIT(@type_list, N';') AS split
            WHERE LTRIM(RTRIM(split.value)) <> N'';

            SELECT TOP (1) @bad = token
            FROM @type_token AS requested
            WHERE NOT EXISTS (
                SELECT 1
                FROM @token_map AS known
                WHERE known.token = requested.token
            );

            IF @bad IS NOT NULL
            BEGIN
                IF @bad IN (
                    N'COLUMN', N'COLUMNS', N'JOB', N'JOBS', N'USER', N'USERS',
                    N'ROLE', N'ROLES', N'PERMISSION', N'PERMISSIONS', N'SQL_USER',
                    N'LOGIN', N'LOGINS'
                )
                    SET @err = N'Object type "' + @bad + N'" is not an object-type filter. Choose column, job, or user with @search_method, and column types with @search_data_type.';
                ELSE
                    SET @err = N'Unknown object type "' + @bad + N'". Use a legacy code such as U, V, P, or FN, or a name such as table, view, procedure, function, trigger, or index. Call @help = 1 for the list.';

                THROW 50002, @err, 1;
            END;

            INSERT INTO #fdo_want (type_code)
            SELECT DISTINCT known.raw_code
            FROM @type_token AS requested
            INNER JOIN @token_map AS known
                ON known.token = requested.token;
        END;

        DECLARE @has_type_filter bit = CASE WHEN EXISTS (SELECT 1 FROM #fdo_want) THEN 1 ELSE 0 END;

        CREATE TABLE #fdo_obj_types (
            type_code nvarchar(10) NOT NULL PRIMARY KEY
        );

        IF @broad = 1 OR @m_constraint = 1
        BEGIN
            INSERT INTO #fdo_obj_types (type_code)
            SELECT code
            FROM (VALUES (N'C'), (N'D'), (N'F'), (N'PK'), (N'UQ'), (N'EC')) AS codes(code)
            WHERE NOT EXISTS (SELECT 1 FROM #fdo_obj_types AS have WHERE have.type_code = codes.code);
        END;

        IF @broad = 1 OR @m_trigger = 1
        BEGIN
            INSERT INTO #fdo_obj_types (type_code)
            SELECT code
            FROM (VALUES (N'TR'), (N'TA')) AS codes(code)
            WHERE NOT EXISTS (SELECT 1 FROM #fdo_obj_types AS have WHERE have.type_code = codes.code);
        END;

        IF @broad = 1 OR @m_type = 1
        BEGIN
            INSERT INTO #fdo_obj_types (type_code)
            SELECT N'TT'
            WHERE NOT EXISTS (SELECT 1 FROM #fdo_obj_types WHERE type_code = N'TT');
        END;

        IF @broad = 1
        BEGIN
            INSERT INTO #fdo_obj_types (type_code)
            SELECT code
            FROM (VALUES
                (N'U'), (N'V'), (N'P'), (N'PC'), (N'FN'), (N'IF'), (N'TF'), (N'FS'), (N'FT'), (N'AF'),
                (N'SN'), (N'SO'), (N'ET'), (N'R'), (N'RF'), (N'X')
            ) AS codes(code)
            WHERE NOT EXISTS (SELECT 1 FROM #fdo_obj_types AS have WHERE have.type_code = codes.code);
        END;

        IF @broad = 1
           AND (
                @include_system = 1
                OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code IN (N'S', N'IT', N'ST'))
           )
        BEGIN
            INSERT INTO #fdo_obj_types (type_code)
            SELECT code
            FROM (VALUES (N'S'), (N'IT'), (N'ST')) AS codes(code)
            WHERE NOT EXISTS (SELECT 1 FROM #fdo_obj_types AS have WHERE have.type_code = codes.code);
        END;

        IF @has_type_filter = 1
        BEGIN
            DELETE target_type
            FROM #fdo_obj_types AS target_type
            WHERE NOT EXISTS (
                SELECT 1
                FROM #fdo_want AS wanted
                WHERE wanted.type_code COLLATE Latin1_General_CI_AS = target_type.type_code COLLATE Latin1_General_CI_AS
            );
        END;

        DECLARE @do_generic bit = CASE WHEN EXISTS (SELECT 1 FROM #fdo_obj_types) THEN 1 ELSE 0 END;

        DECLARE @do_column bit = CASE WHEN @m_column = 1 OR @has_data_type = 1 THEN 1 ELSE 0 END;
        DECLARE @do_job bit = @m_job;
        DECLARE @do_user bit = @m_user;
        DECLARE @permission_mode int = CASE
            WHEN @m_permission = 1 THEN 2
            WHEN @m_user = 1 THEN 1
            ELSE 0
        END;

        DECLARE @do_index bit = CASE
            WHEN (@broad = 1 OR @m_index = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'INDEX'))
            THEN 1 ELSE 0 END;
        DECLARE @do_statistic bit = CASE
            WHEN (@broad = 1 OR @m_statistic = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'STATISTIC'))
            THEN 1 ELSE 0 END;
        DECLARE @do_schema bit = CASE
            WHEN (@broad = 1 OR @m_schema = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'SCHEMA'))
            THEN 1 ELSE 0 END;
        DECLARE @do_alias bit = CASE
            WHEN (@broad = 1 OR @m_type = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'ALIAS'))
            THEN 1 ELSE 0 END;
        DECLARE @do_xml bit = CASE
            WHEN (@broad = 1 OR @m_xml = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'XML_SCHEMA'))
            THEN 1 ELSE 0 END;
        DECLARE @do_assembly bit = CASE
            WHEN (@broad = 1 OR @m_assembly = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'ASSEMBLY'))
            THEN 1 ELSE 0 END;
        DECLARE @do_pf bit = CASE
            WHEN (@broad = 1 OR @m_partition = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'PARTITION_FUNCTION'))
            THEN 1 ELSE 0 END;
        DECLARE @do_ps bit = CASE
            WHEN (@broad = 1 OR @m_partition = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'PARTITION_SCHEME'))
            THEN 1 ELSE 0 END;
        DECLARE @do_ft_catalog bit = CASE
            WHEN (@broad = 1 OR @m_fulltext = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'FULLTEXT_CATALOG'))
            THEN 1 ELSE 0 END;
        DECLARE @do_ft_index bit = CASE
            WHEN (@broad = 1 OR @m_fulltext = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'FULLTEXT_INDEX'))
            THEN 1 ELSE 0 END;
        DECLARE @do_msg bit = CASE
            WHEN (@broad = 1 OR @m_broker = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'MESSAGE_TYPE'))
            THEN 1 ELSE 0 END;
        DECLARE @do_contract bit = CASE
            WHEN (@broad = 1 OR @m_broker = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'CONTRACT'))
            THEN 1 ELSE 0 END;
        DECLARE @do_service bit = CASE
            WHEN (@broad = 1 OR @m_broker = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'SERVICE'))
            THEN 1 ELSE 0 END;
        DECLARE @do_route bit = CASE
            WHEN (@broad = 1 OR @m_broker = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'ROUTE'))
            THEN 1 ELSE 0 END;
        DECLARE @do_queue bit = CASE
            WHEN (@broad = 1 OR @m_broker = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'SQ'))
            THEN 1 ELSE 0 END;
        DECLARE @do_ddl bit = CASE
            WHEN (@broad = 1 OR @m_trigger = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'DDL_TRIGGER'))
            THEN 1 ELSE 0 END;
        DECLARE @do_plan bit = CASE
            WHEN @broad = 1
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'PG'))
            THEN 1 ELSE 0 END;
        DECLARE @do_server_trigger bit = CASE
            WHEN (@broad = 1 OR @m_trigger = 1)
             AND (@has_type_filter = 0 OR EXISTS (SELECT 1 FROM #fdo_want WHERE type_code = N'SERVER_TRIGGER'))
            THEN 1 ELSE 0 END;

        IF @has_obj_filter = 1
           AND @do_generic = 0
           AND @do_index = 0
           AND @do_statistic = 0
           AND @do_schema = 0
           AND @do_alias = 0
           AND @do_xml = 0
           AND @do_assembly = 0
           AND @do_pf = 0
           AND @do_ps = 0
           AND @do_ft_catalog = 0
           AND @do_ft_index = 0
           AND @do_msg = 0
           AND @do_contract = 0
           AND @do_service = 0
           AND @do_route = 0
           AND @do_queue = 0
           AND @do_ddl = 0
           AND @do_plan = 0
           AND @do_server_trigger = 0
            THROW 50013, N'@search_object_type does not match @search_method. Omit @search_method to search that object type, or choose a method that returns it.', 1;

        DECLARE @pattern nvarchar(max) = NULL;

        IF @search_text IS NOT NULL AND @search_text <> N''
        BEGIN
            SET @pattern = N'%' + REPLACE(REPLACE(REPLACE(REPLACE(@search_text,
                N'\', N'\\'),
                N'%', N'\%'),
                N'_', N'\_'),
                N'[', N'\[') + N'%';
        END;

        CREATE TABLE #fdo_coltypes (
            base_name nvarchar(128) NOT NULL,
            match_kind varchar(12) NOT NULL,
            length_value int NULL,
            precision_value int NULL,
            scale_value int NULL
        );

        IF @search_data_type IS NOT NULL
           AND LTRIM(RTRIM(REPLACE(REPLACE(@search_data_type, CHAR(13), N''), CHAR(10), N''))) <> N''
        BEGIN
            DECLARE @col_list nvarchar(400) = REPLACE(REPLACE(REPLACE(CONVERT(nvarchar(400), @search_data_type), CHAR(13), N';'), CHAR(10), N';'), CHAR(9), N' ');
            DECLARE @col_len int = LEN(@col_list);
            DECLARE @col_pos int = 1;
            DECLARE @col_depth int = 0;
            DECLARE @col_start int = 1;
            DECLARE @col_char nchar(1);
            DECLARE @col_token nvarchar(400);
            DECLARE @open int;
            DECLARE @close int;
            DECLARE @base nvarchar(128);
            DECLARE @inside nvarchar(128);
            DECLARE @comma int;
            DECLARE @match_kind varchar(12);
            DECLARE @length_value int;
            DECLARE @precision_value int;
            DECLARE @scale_value int;
            DECLARE @left_arg nvarchar(40);
            DECLARE @right_arg nvarchar(40);

            WHILE @col_pos <= @col_len + 1
            BEGIN
                IF @col_pos <= @col_len
                    SET @col_char = SUBSTRING(@col_list, @col_pos, 1);
                ELSE
                    SET @col_char = N';';

                IF @col_char = N'(' AND @col_pos <= @col_len
                    SET @col_depth = @col_depth + 1;
                ELSE IF @col_char = N')' AND @col_pos <= @col_len AND @col_depth > 0
                    SET @col_depth = @col_depth - 1;
                ELSE IF @col_depth = 0 AND (@col_char IN (N',', N';'))
                BEGIN
                    SET @col_token = LTRIM(RTRIM(SUBSTRING(@col_list, @col_start, @col_pos - @col_start)));

                    IF @col_token <> N''
                    BEGIN
                        SET @open = CHARINDEX(N'(', @col_token);
                        SET @close = CHARINDEX(N')', @col_token);

                        IF (@open = 0 AND @close <> 0)
                           OR (@open > 0 AND (@close < @open OR @close <> LEN(@col_token) OR CHARINDEX(N'(', @col_token, @open + 1) > 0))
                        BEGIN
                            SET @err = N'Malformed column data type "' + @col_token + N'". Use a name such as nvarchar(50), decimal(10,2), or datetime2(3).';
                            THROW 50003, @err, 1;
                        END;

                        IF @open = 0
                        BEGIN
                            SET @base = LOWER(@col_token);
                            SET @inside = NULL;
                        END
                        ELSE
                        BEGIN
                            SET @base = LOWER(LTRIM(RTRIM(LEFT(@col_token, @open - 1))));
                            SET @inside = LOWER(LTRIM(RTRIM(SUBSTRING(@col_token, @open + 1, @close - @open - 1))));
                            SET @inside = REPLACE(@inside, N' ', N'');
                        END;

                        IF @base IN (N'integer') SET @base = N'int';
                        IF @base IN (N'character varying', N'char varying') SET @base = N'varchar';
                        IF @base = N'character' SET @base = N'char';
                        IF @base IN (N'national character varying', N'national char varying') SET @base = N'nvarchar';
                        IF @base IN (N'national character', N'national char') SET @base = N'nchar';
                        IF @base = N'dec' SET @base = N'decimal';
                        IF @base = N'double precision' SET @base = N'float';
                        IF @base = N'binary varying' SET @base = N'varbinary';
                        IF @base = N'rowversion' SET @base = N'timestamp';

                        SET @match_kind = 'any';
                        SET @length_value = NULL;
                        SET @precision_value = NULL;
                        SET @scale_value = NULL;

                        IF @inside IS NOT NULL
                        BEGIN
                            IF @inside = N'max'
                            BEGIN
                                IF @base NOT IN (N'varchar', N'nvarchar', N'varbinary')
                                BEGIN
                                    SET @err = N'Malformed column data type "' + @col_token + N'". Only varchar, nvarchar, and varbinary accept (max).';
                                    THROW 50003, @err, 1;
                                END;

                                SET @match_kind = 'char';
                                SET @length_value = -1;
                            END
                            ELSE IF @base IN (N'varchar', N'char', N'nvarchar', N'nchar', N'varbinary', N'binary')
                            BEGIN
                                IF @inside LIKE N'%[^0-9]%' OR @inside = N''
                                BEGIN
                                    SET @err = N'Malformed column data type "' + @col_token + N'". Length must be a positive integer or max.';
                                    THROW 50003, @err, 1;
                                END;

                                SET @match_kind = 'char';
                                SET @length_value = CONVERT(int, @inside);
                            END
                            ELSE IF @base IN (N'decimal', N'numeric')
                            BEGIN
                                SET @comma = CHARINDEX(N',', @inside);
                                IF @comma = 0
                                BEGIN
                                    SET @left_arg = @inside;
                                    SET @right_arg = N'0';
                                END
                                ELSE
                                BEGIN
                                    SET @left_arg = LEFT(@inside, @comma - 1);
                                    SET @right_arg = SUBSTRING(@inside, @comma + 1, 40);
                                END;

                                IF @left_arg LIKE N'%[^0-9]%' OR @right_arg LIKE N'%[^0-9]%' OR @left_arg = N'' OR @right_arg = N''
                                BEGIN
                                    SET @err = N'Malformed column data type "' + @col_token + N'". Use decimal(precision,scale).';
                                    THROW 50003, @err, 1;
                                END;

                                SET @match_kind = 'decimal';
                                SET @precision_value = CONVERT(int, @left_arg);
                                SET @scale_value = CONVERT(int, @right_arg);
                            END
                            ELSE IF @base IN (N'datetime2', N'datetimeoffset', N'time')
                            BEGIN
                                IF @inside LIKE N'%[^0-9]%' OR @inside = N''
                                BEGIN
                                    SET @err = N'Malformed column data type "' + @col_token + N'". Scale must be an integer.';
                                    THROW 50003, @err, 1;
                                END;

                                SET @match_kind = 'scale';
                                SET @scale_value = CONVERT(int, @inside);
                            END
                            ELSE IF @base = N'float'
                            BEGIN
                                IF @inside LIKE N'%[^0-9]%' OR @inside = N''
                                BEGIN
                                    SET @err = N'Malformed column data type "' + @col_token + N'".';
                                    THROW 50003, @err, 1;
                                END;

                                SET @match_kind = 'precision';
                                SET @precision_value = CONVERT(int, @inside);
                            END
                            ELSE
                            BEGIN
                                SET @err = N'Malformed column data type "' + @col_token + N'". This type does not take a length or scale in the filter.';
                                THROW 50003, @err, 1;
                            END;
                        END;

                        INSERT INTO #fdo_coltypes (base_name, match_kind, length_value, precision_value, scale_value)
                        VALUES (@base, @match_kind, @length_value, @precision_value, @scale_value);
                    END;

                    SET @col_start = @col_pos + 1;
                END;

                SET @col_pos = @col_pos + 1;
            END;

            IF @col_depth <> 0
            BEGIN
                SET @err = N'Malformed column data type "' + @col_list + N'". Use a name such as nvarchar(50), decimal(10,2), or datetime2(3).';
                THROW 50003, @err, 1;
            END;
        END;

        DECLARE @has_coltype bit = CASE WHEN EXISTS (SELECT 1 FROM #fdo_coltypes) THEN 1 ELSE 0 END;
        DECLARE @do_parameter bit = @has_coltype;
        DECLARE @database_filter bit = 0;

        IF @database_list IS NOT NULL
           AND LTRIM(RTRIM(REPLACE(REPLACE(CONVERT(nvarchar(4000), @database_list), CHAR(13), N''), CHAR(10), N''))) <> N''
            SET @database_filter = 1;

        CREATE TABLE #fdo_requested (
            token nvarchar(256) NOT NULL PRIMARY KEY
        );

        CREATE TABLE #fdo_dbs (
            database_name sysname NOT NULL PRIMARY KEY
        );

        IF @database_filter = 1
        BEGIN
            DECLARE @db_list nvarchar(4000) = REPLACE(REPLACE(REPLACE(CONVERT(nvarchar(4000), @database_list), CHAR(13), N';'), CHAR(10), N';'), N',', N';');

            INSERT INTO #fdo_requested (token)
            SELECT DISTINCT
                CASE
                    WHEN LEFT(item, 1) = N'[' AND RIGHT(item, 1) = N']' AND LEN(item) >= 2
                        THEN REPLACE(SUBSTRING(item, 2, LEN(item) - 2), N']]', N']')
                    ELSE item
                END
            FROM (
                SELECT LTRIM(RTRIM(split.value)) AS item
                FROM STRING_SPLIT(@db_list, N';') AS split
                WHERE LTRIM(RTRIM(split.value)) <> N''
            ) AS items
            WHERE CASE
                    WHEN LEFT(item, 1) = N'[' AND RIGHT(item, 1) = N']' AND LEN(item) >= 2
                        THEN REPLACE(SUBSTRING(item, 2, LEN(item) - 2), N']]', N']')
                    ELSE item
                  END <> N'';

            IF EXISTS (
                SELECT 1
                FROM #fdo_requested
                WHERE token COLLATE Latin1_General_CI_AS = N'tempdb'
            )
                THROW 50005, N'tempdb is not searched by sp_FindDbObject.', 1;

            DECLARE @missing nvarchar(max);
            SELECT @missing = STUFF((
                SELECT N', ' + requested.token
                FROM #fdo_requested AS requested
                WHERE NOT EXISTS (
                    SELECT 1
                    FROM sys.databases AS db
                    WHERE db.name COLLATE Latin1_General_CI_AS = requested.token COLLATE Latin1_General_CI_AS
                )
                ORDER BY requested.token
                FOR XML PATH(N''), TYPE
            ).value(N'.', N'nvarchar(max)'), 1, 2, N'');

            IF @missing IS NOT NULL
            BEGIN
                SET @err = N'Database not found: ' + @missing + N'.';
                THROW 50004, @err, 1;
            END;

            DECLARE @unavailable nvarchar(max);
            SELECT @unavailable = STUFF((
                SELECT N', ' + db.name + N' (' + db.state_desc + N')'
                FROM #fdo_requested AS requested
                INNER JOIN sys.databases AS db
                    ON db.name COLLATE Latin1_General_CI_AS = requested.token COLLATE Latin1_General_CI_AS
                WHERE db.state <> 0
                   OR HAS_DBACCESS(db.name) <> 1
                ORDER BY db.name
                FOR XML PATH(N''), TYPE
            ).value(N'.', N'nvarchar(max)'), 1, 2, N'');

            IF @unavailable IS NOT NULL
            BEGIN
                SET @err = N'Database is not online or not accessible: ' + @unavailable + N'.';
                THROW 50006, @err, 1;
            END;

            INSERT INTO #fdo_dbs (database_name)
            SELECT db.name
            FROM sys.databases AS db
            INNER JOIN #fdo_requested AS requested
                ON db.name COLLATE Latin1_General_CI_AS = requested.token COLLATE Latin1_General_CI_AS
            WHERE db.state = 0
              AND HAS_DBACCESS(db.name) = 1
              AND db.name <> N'tempdb';
        END
        ELSE
        BEGIN
            INSERT INTO #fdo_dbs (database_name)
            SELECT db.name
            FROM sys.databases AS db
            WHERE db.name <> N'tempdb'
              AND db.state = 0
              AND HAS_DBACCESS(db.name) = 1
              AND db.source_database_id IS NULL;
        END;

        DECLARE @include_server bit = CASE
            WHEN @database_filter = 0 THEN 1
            WHEN EXISTS (
                SELECT 1
                FROM #fdo_dbs
                WHERE database_name COLLATE Latin1_General_CI_AS = N'master'
            ) THEN 1
            ELSE 0
        END;

        CREATE TABLE #fdo_results (
            database_name nvarchar(256) NULL,
            schema_name nvarchar(256) NULL,
            object_name nvarchar(256) NOT NULL,
            object_type nvarchar(256) NULL,
            type_code nvarchar(128) NULL,
            parent_schema nvarchar(256) NULL,
            parent_name nvarchar(256) NULL,
            parent_kind nvarchar(40) NULL,
            detail nvarchar(4000) NULL,
            match_on nvarchar(40) NOT NULL,
            definition nvarchar(max) NULL
        );

        DECLARE @db sysname;
        DECLARE @next sysname;
        DECLARE @stmt nvarchar(max);
        DECLARE @params nvarchar(400) = N'@database_name sysname, @pattern nvarchar(max), @include_system bit, @has_type_filter bit, @has_coltype bit, @permission_mode int';

        DECLARE @q_generic nvarchar(max) = N'';
        SET @q_generic = @q_generic + N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, parent_kind, detail, match_on, definition
)
SELECT
    @database_name,
    COALESCE(ttsch.name, sch.name),
    COALESCE(tt.name, obj.name),
    CAST(NULL AS nvarchar(128)),
    RTRIM(obj.type),
    psch.name,
    parent_obj.name,
    CASE RTRIM(parent_obj.type)
        WHEN N''U'' THEN N''TABLE''
        WHEN N''V'' THEN N''VIEW''
        WHEN N''TT'' THEN N''TYPE''
        WHEN N''IF'' THEN N''FUNCTION''
        WHEN N''TF'' THEN N''FUNCTION''
        WHEN N''FT'' THEN N''FUNCTION''
        WHEN N''ET'' THEN N''TABLE''
        ELSE NULL
    END,
    LEFT(CASE RTRIM(obj.type)
        WHEN N''SN'' THEN syn.base_object_name
        WHEN N''SO'' THEN TYPE_NAME(seq.system_type_id)
            + N'' start '' + CONVERT(nvarchar(40), seq.start_value)
            + N'' increment '' + CONVERT(nvarchar(40), seq.increment)
        WHEN N''F'' THEN N''REFERENCES ''
            + ISNULL(OBJECT_SCHEMA_NAME(fk.referenced_object_id) + N''.'', N'''')
            + ISNULL(OBJECT_NAME(fk.referenced_object_id), N''?'')
        WHEN N''C'' THEN chk.definition
        WHEN N''D'' THEN dfc.definition
        WHEN N''PK'' THEN pki.type_desc
        WHEN N''UQ'' THEN pki.type_desc
        WHEN N''U'' THEN
            CASE
                WHEN tbl.is_node = 1 THEN N''NODE''
                WHEN tbl.is_edge = 1 THEN N''EDGE''
                WHEN tbl.is_memory_optimized = 1 THEN N''MEMORY_OPTIMIZED''
                WHEN tbl.is_external = 1 THEN N''EXTERNAL''
                ELSE NULL
            END
        WHEN N''TR'' THEN trg.events
        WHEN N''TA'' THEN trg.events
        ELSE NULL
    END, 4000),
    CASE
        WHEN @pattern IS NULL THEN N''catalog''
        WHEN COALESCE(tt.name, obj.name) COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        ELSE N''definition''
    END,
    COALESCE(mod.definition, chk.definition, dfc.definition)
FROM sys.objects AS obj
INNER JOIN #fdo_obj_types AS ot
    ON ot.type_code COLLATE Latin1_General_CI_AS = RTRIM(obj.type) COLLATE Latin1_General_CI_AS
LEFT JOIN sys.schemas AS sch
    ON sch.schema_id = obj.schema_id
LEFT JOIN sys.objects AS parent_obj
    ON parent_obj.object_id = obj.parent_object_id
LEFT JOIN sys.schemas AS psch
    ON psch.schema_id = parent_obj.schema_id
LEFT JOIN sys.sql_modules AS mod
    ON mod.object_id = obj.object_id
LEFT JOIN sys.check_constraints AS chk
    ON chk.object_id = obj.object_id
LEFT JOIN sys.default_constraints AS dfc
    ON dfc.object_id = obj.object_id
LEFT JOIN sys.foreign_keys AS fk
    ON fk.object_id = obj.object_id
LEFT JOIN sys.synonyms AS syn
    ON syn.object_id = obj.object_id
LEFT JOIN sys.sequences AS seq
    ON seq.object_id = obj.object_id
LEFT JOIN sys.tables AS tbl
    ON tbl.object_id = obj.object_id
LEFT JOIN sys.table_types AS tt
    ON tt.type_table_object_id = obj.object_id
LEFT JOIN sys.schemas AS ttsch
    ON ttsch.schema_id = tt.schema_id
LEFT JOIN sys.types AS ttu
    ON ttu.user_type_id = tt.user_type_id
LEFT JOIN sys.key_constraints AS kc
    ON kc.object_id = obj.object_id
LEFT JOIN sys.indexes AS pki
    ON pki.object_id = kc.parent_object_id
   AND pki.index_id = kc.unique_index_id
OUTER APPLY (
    SELECT STUFF((
        SELECT N'', '' + te.type_desc
        FROM sys.trigger_events AS te
        WHERE te.object_id = obj.object_id
        ORDER BY te.type_desc
        FOR XML PATH(N''''), TYPE
    ).value(N''.'', N''nvarchar(4000)'') COLLATE DATABASE_DEFAULT, 1, 2, N'''') AS events
) AS trg
WHERE obj.name IS NOT NULL
  AND RTRIM(obj.type) NOT IN (N''PG'', N''SQ'')
  AND (
        @include_system = 1
        OR obj.is_ms_shipped = 0
        OR ttu.is_user_defined = 1
        OR (
            @has_type_filter = 1
            AND RTRIM(obj.type) COLLATE Latin1_General_CI_AS IN (
                N''S'' COLLATE Latin1_General_CI_AS,
                N''IT'' COLLATE Latin1_General_CI_AS,
                N''ST'' COLLATE Latin1_General_CI_AS,
                N''X'' COLLATE Latin1_General_CI_AS
            )
            AND RTRIM(obj.type) COLLATE Latin1_General_CI_AS IN (
                SELECT wanted.type_code COLLATE Latin1_General_CI_AS
                FROM #fdo_want AS wanted
            )
        )
      )
  AND (
        @pattern IS NULL
        OR COALESCE(tt.name, obj.name) COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR mod.definition COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR chk.definition COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR dfc.definition COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_column nvarchar(max) = N'';
        SET @q_column = @q_column + N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, parent_kind, detail, match_on, definition
)
SELECT
    @database_name,
    COALESCE(ttsch.name, sch.name),
    col.name,
    CASE obj.type
        WHEN N''U'' THEN N''Table column''
        WHEN N''V'' THEN N''View column''
        WHEN N''TT'' THEN N''Table type column''
        WHEN N''IF'' THEN N''Function column''
        WHEN N''TF'' THEN N''Function column''
        WHEN N''FT'' THEN N''Function column''
        WHEN N''ET'' THEN N''External table column''
        ELSE N''Column''
    END,
    CASE obj.type
        WHEN N''U'' THEN N''TABLE_COLUMN''
        WHEN N''V'' THEN N''VIEW_COLUMN''
        WHEN N''TT'' THEN N''TABLE_TYPE_COLUMN''
        WHEN N''IF'' THEN N''FUNCTION_COLUMN''
        WHEN N''TF'' THEN N''FUNCTION_COLUMN''
        WHEN N''FT'' THEN N''FUNCTION_COLUMN''
        WHEN N''ET'' THEN N''TABLE_COLUMN''
        ELSE N''COLUMN''
    END,
    COALESCE(ttsch.name, sch.name),
    COALESCE(tt.name, obj.name),
    CASE obj.type
        WHEN N''U'' THEN N''TABLE''
        WHEN N''V'' THEN N''VIEW''
        WHEN N''TT'' THEN N''TYPE''
        WHEN N''IF'' THEN N''FUNCTION''
        WHEN N''TF'' THEN N''FUNCTION''
        WHEN N''FT'' THEN N''FUNCTION''
        WHEN N''ET'' THEN N''TABLE''
        ELSE NULL
    END,
    LEFT(
        CASE WHEN cc.column_id IS NOT NULL THEN N''computed '' ELSE N'''' END
        + CASE
            WHEN ut.user_type_id <> ut.system_type_id THEN ISNULL(tsch.name + N''.'', N'''') + ut.name + N'' ('' + fmt.formatted + N'')''
            ELSE fmt.formatted
          END
    , 4000),
    CASE
        WHEN @pattern IS NOT NULL
         AND col.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        WHEN @pattern IS NOT NULL
         AND cc.definition COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''definition''
        WHEN @has_coltype = 1 THEN N''data_type''
        ELSE N''catalog''
    END,
    cc.definition
FROM sys.columns AS col
INNER JOIN sys.objects AS obj
    ON obj.object_id = col.object_id
INNER JOIN sys.schemas AS sch
    ON sch.schema_id = obj.schema_id
INNER JOIN sys.types AS ut
    ON ut.user_type_id = col.user_type_id
INNER JOIN sys.types AS bt
    ON bt.user_type_id = ut.system_type_id
LEFT JOIN sys.schemas AS tsch
    ON tsch.schema_id = ut.schema_id
   AND ut.user_type_id <> ut.system_type_id
LEFT JOIN sys.computed_columns AS cc
    ON cc.object_id = col.object_id
   AND cc.column_id = col.column_id
LEFT JOIN sys.table_types AS tt
    ON tt.type_table_object_id = obj.object_id
LEFT JOIN sys.schemas AS ttsch
    ON ttsch.schema_id = tt.schema_id
LEFT JOIN sys.types AS ttu
    ON ttu.user_type_id = tt.user_type_id
CROSS APPLY (
    SELECT CASE
        WHEN bt.name IN (N''varchar'', N''char'', N''varbinary'', N''binary'')
            THEN bt.name + N''('' + CASE WHEN col.max_length = -1 THEN N''max'' ELSE CONVERT(nvarchar(10), col.max_length) END + N'')''
        WHEN bt.name IN (N''nvarchar'', N''nchar'')
            THEN bt.name + N''('' + CASE WHEN col.max_length = -1 THEN N''max'' ELSE CONVERT(nvarchar(10), col.max_length / 2) END + N'')''
        WHEN bt.name IN (N''decimal'', N''numeric'')
            THEN bt.name + N''('' + CONVERT(nvarchar(10), col.precision) + N'','' + CONVERT(nvarchar(10), col.scale) + N'')''
        WHEN bt.name IN (N''datetime2'', N''datetimeoffset'', N''time'')
            THEN bt.name + N''('' + CONVERT(nvarchar(10), col.scale) + N'')''
        ELSE bt.name
    END AS formatted
) AS fmt
WHERE col.name IS NOT NULL
  AND obj.type IN (N''U'', N''V'', N''TT'', N''ET'', N''IF'', N''TF'', N''FT'')
  AND (@include_system = 1 OR obj.is_ms_shipped = 0 OR ttu.is_user_defined = 1)
  AND (
        @include_system = 1
        OR @pattern IS NOT NULL
        OR col.name NOT LIKE N''$%''
      )
  AND (
        @pattern IS NULL
        OR col.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR cc.definition COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      )
  AND (
        @has_coltype = 0
        OR EXISTS (
            SELECT 1
            FROM #fdo_coltypes AS ct
            WHERE (
                    LOWER(ut.name) COLLATE Latin1_General_CI_AS = ct.base_name COLLATE Latin1_General_CI_AS
                    OR LOWER(bt.name) COLLATE Latin1_General_CI_AS = ct.base_name COLLATE Latin1_General_CI_AS
                    OR (
                        ct.base_name COLLATE Latin1_General_CI_AS IN (N''decimal'' COLLATE Latin1_General_CI_AS, N''numeric'' COLLATE Latin1_General_CI_AS)
                        AND LOWER(bt.name) COLLATE Latin1_General_CI_AS IN (N''decimal'' COLLATE Latin1_General_CI_AS, N''numeric'' COLLATE Latin1_General_CI_AS)
                    )
                  )
              AND (
                    ct.match_kind COLLATE Latin1_General_CI_AS = N''any'' COLLATE Latin1_General_CI_AS
                    OR (
                        ct.match_kind COLLATE Latin1_General_CI_AS = N''char'' COLLATE Latin1_General_CI_AS
                        AND (
                            (ct.length_value = -1 AND col.max_length = -1)
                            OR (
                                ct.length_value > 0
                                AND col.max_length = CASE
                                    WHEN LOWER(bt.name) COLLATE Latin1_General_CI_AS IN (N''nvarchar'' COLLATE Latin1_General_CI_AS, N''nchar'' COLLATE Latin1_General_CI_AS) THEN ct.length_value * 2
                                    ELSE ct.length_value
                                END
                            )
                        )
                    )
                    OR (
                        ct.match_kind COLLATE Latin1_General_CI_AS = N''decimal'' COLLATE Latin1_General_CI_AS
                        AND col.precision = ct.precision_value
                        AND (ct.scale_value IS NULL OR col.scale = ct.scale_value)
                    )
                    OR (
                        ct.match_kind COLLATE Latin1_General_CI_AS = N''scale'' COLLATE Latin1_General_CI_AS
                        AND col.scale = ct.scale_value
                    )
                    OR (
                        ct.match_kind COLLATE Latin1_General_CI_AS = N''precision'' COLLATE Latin1_General_CI_AS
                        AND col.precision = ct.precision_value
                    )
                  )
        )
      );';

        DECLARE @q_index nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, parent_kind, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    ix.name,
    CASE ix.type
        WHEN 1 THEN N''Clustered index''
        WHEN 2 THEN N''Nonclustered index''
        WHEN 3 THEN N''XML index''
        WHEN 4 THEN N''Spatial index''
        WHEN 5 THEN N''Clustered columnstore index''
        WHEN 6 THEN N''Nonclustered columnstore index''
        WHEN 7 THEN N''Nonclustered hash index''
        ELSE N''Index''
    END,
    N''INDEX'',
    sch.name,
    obj.name,
    CASE obj.type WHEN N''V'' THEN N''VIEW'' WHEN N''TT'' THEN N''TYPE'' ELSE N''TABLE'' END,
    LEFT(
        ISNULL(ix.type_desc, N''INDEX'')
        + N'' (''
        + ISNULL(STUFF((
            SELECT N'', '' + c.name
            FROM sys.index_columns AS ic
            INNER JOIN sys.columns AS c
                ON c.object_id = ic.object_id
               AND c.column_id = ic.column_id
            WHERE ic.object_id = ix.object_id
              AND ic.index_id = ix.index_id
              AND ic.is_included_column = 0
            ORDER BY CASE WHEN ic.key_ordinal = 0 THEN 1000 + ic.index_column_id ELSE ic.key_ordinal END
            FOR XML PATH(N''''), TYPE
        ).value(N''.'', N''nvarchar(4000)'') COLLATE DATABASE_DEFAULT, 1, 2, N''''), N'''')
        + N'')''
        + ISNULL(N'' FILTER '' + ix.filter_definition, N'''')
    , 4000),
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.indexes AS ix
INNER JOIN sys.objects AS obj
    ON obj.object_id = ix.object_id
INNER JOIN sys.schemas AS sch
    ON sch.schema_id = obj.schema_id
WHERE ix.name IS NOT NULL
  AND ix.index_id > 0
  AND ix.is_hypothetical = 0
  AND ix.is_primary_key = 0
  AND ix.is_unique_constraint = 0
  AND (@include_system = 1 OR obj.is_ms_shipped = 0)
  AND (
        obj.type IN (N''U'', N''V'', N''TT'')
        OR (@include_system = 1 AND obj.is_ms_shipped = 1)
      )
  AND (
        @pattern IS NULL
        OR ix.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_statistic nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, parent_kind, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    st.name,
    CAST(NULL AS nvarchar(128)),
    N''STATISTIC'',
    sch.name,
    obj.name,
    CASE obj.type WHEN N''V'' THEN N''VIEW'' WHEN N''TT'' THEN N''TYPE'' ELSE N''TABLE'' END,
    LEFT(
        CASE
            WHEN st.user_created = 1 THEN N''user-created''
            WHEN st.auto_created = 1 THEN N''auto-created''
            ELSE N''index''
        END
        + N'' (''
        + ISNULL(STUFF((
            SELECT N'', '' + c.name
            FROM sys.stats_columns AS sc
            INNER JOIN sys.columns AS c
                ON c.object_id = sc.object_id
               AND c.column_id = sc.column_id
            WHERE sc.object_id = st.object_id
              AND sc.stats_id = st.stats_id
            ORDER BY sc.stats_column_id
            FOR XML PATH(N''''), TYPE
        ).value(N''.'', N''nvarchar(4000)'') COLLATE DATABASE_DEFAULT, 1, 2, N''''), N'''')
        + N'')''
    , 4000),
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.stats AS st
INNER JOIN sys.objects AS obj
    ON obj.object_id = st.object_id
INNER JOIN sys.schemas AS sch
    ON sch.schema_id = obj.schema_id
WHERE st.name IS NOT NULL
  AND (@include_system = 1 OR obj.is_ms_shipped = 0)
  AND (
        st.user_created = 1
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND NOT EXISTS (
        SELECT 1
        FROM sys.indexes AS ix
        WHERE ix.object_id = st.object_id
          AND ix.name = st.name
      )
  AND (
        @pattern IS NULL
        OR st.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_schema nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    sch.name,
    CAST(NULL AS nvarchar(128)),
    N''SCHEMA'',
    NULL,
    NULL,
    LEFT(N''owner: '' + ISNULL(dp.name, N''?''), 4000),
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.schemas AS sch
LEFT JOIN sys.database_principals AS dp
    ON dp.principal_id = sch.principal_id
WHERE (
        @pattern IS NULL
        OR sch.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      )
  AND (
        @include_system = 1
        OR @pattern IS NOT NULL
        OR sch.name NOT IN (N''sys'', N''INFORMATION_SCHEMA'', N''guest'')
      );';

        DECLARE @q_alias nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    typ.name,
    CAST(NULL AS nvarchar(128)),
    N''ALIAS'',
    NULL,
    NULL,
    TYPE_NAME(typ.system_type_id)
        + CASE WHEN typ.is_nullable = 1 THEN N'' NULL'' ELSE N'' NOT NULL'' END,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.types AS typ
INNER JOIN sys.schemas AS sch
    ON sch.schema_id = typ.schema_id
WHERE typ.is_user_defined = 1
  AND typ.is_table_type = 0
  AND (
        @pattern IS NULL
        OR typ.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_xml nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    xsc.name,
    CAST(NULL AS nvarchar(128)),
    N''XML_SCHEMA'',
    NULL,
    NULL,
    NULL,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.xml_schema_collections AS xsc
INNER JOIN sys.schemas AS sch
    ON sch.schema_id = xsc.schema_id
WHERE (
        @include_system = 1
        OR @pattern IS NOT NULL
        OR sch.name <> N''sys''
      )
  AND (
        @pattern IS NULL
        OR xsc.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_assembly nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    asm.name,
    CAST(NULL AS nvarchar(128)),
    N''ASSEMBLY'',
    NULL,
    NULL,
    asm.permission_set_desc,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.assemblies AS asm
WHERE asm.name IS NOT NULL
  AND (
        asm.is_user_defined = 1
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR asm.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_pf nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    pf.name,
    CAST(NULL AS nvarchar(128)),
    N''PARTITION_FUNCTION'',
    NULL,
    NULL,
    TYPE_NAME(pp.system_type_id)
        + CASE WHEN pf.boundary_value_on_right = 1 THEN N'' RANGE RIGHT'' ELSE N'' RANGE LEFT'' END,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.partition_functions AS pf
LEFT JOIN sys.partition_parameters AS pp
    ON pp.function_id = pf.function_id
   AND pp.parameter_id = 1
WHERE pf.name IS NOT NULL
  AND (
        pf.is_system = 0
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR pf.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_ps nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    ps.name,
    CAST(NULL AS nvarchar(128)),
    N''PARTITION_SCHEME'',
    NULL,
    pf.name,
    N''function '' + pf.name,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.partition_schemes AS ps
INNER JOIN sys.partition_functions AS pf
    ON pf.function_id = ps.function_id
WHERE ps.name IS NOT NULL
  AND (
        ps.is_system = 0
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR ps.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR pf.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_ft_catalog nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    cat.name,
    CAST(NULL AS nvarchar(128)),
    N''FULLTEXT_CATALOG'',
    NULL,
    NULL,
    CASE WHEN cat.is_default = 1 THEN N''default catalog'' ELSE N''catalog'' END,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.fulltext_catalogs AS cat
WHERE cat.name IS NOT NULL
  AND (
        @pattern IS NULL
        OR cat.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_ft_index nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    cat.name,
    CAST(NULL AS nvarchar(128)),
    N''FULLTEXT_INDEX'',
    sch.name,
    obj.name,
    N''on '' + obj.name,
    CASE
        WHEN @pattern IS NULL THEN N''catalog''
        WHEN obj.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        ELSE N''catalog''
    END,
    NULL
FROM sys.fulltext_indexes AS fti
INNER JOIN sys.objects AS obj
    ON obj.object_id = fti.object_id
INNER JOIN sys.schemas AS sch
    ON sch.schema_id = obj.schema_id
INNER JOIN sys.fulltext_catalogs AS cat
    ON cat.fulltext_catalog_id = fti.fulltext_catalog_id
WHERE (@include_system = 1 OR obj.is_ms_shipped = 0)
  AND (
        @pattern IS NULL
        OR obj.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR cat.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_msg nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    mt.name,
    CAST(NULL AS nvarchar(128)),
    N''MESSAGE_TYPE'',
    NULL,
    NULL,
    mt.validation_desc,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.service_message_types AS mt
WHERE mt.name IS NOT NULL
  AND (
        mt.message_type_id >= 65536
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR mt.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_contract nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    ct.name,
    CAST(NULL AS nvarchar(128)),
    N''CONTRACT'',
    NULL,
    NULL,
    NULL,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.service_contracts AS ct
WHERE ct.name IS NOT NULL
  AND (
        ct.service_contract_id >= 65536
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR ct.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_service nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    svc.name,
    CAST(NULL AS nvarchar(128)),
    N''SERVICE'',
    NULL,
    q.name,
    CASE WHEN q.name IS NOT NULL THEN N''queue '' + q.name ELSE NULL END,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.services AS svc
LEFT JOIN sys.service_queues AS q
    ON q.object_id = svc.service_queue_id
WHERE svc.name IS NOT NULL
  AND (
        svc.service_id >= 65536
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR svc.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_route nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    rt.name,
    CAST(NULL AS nvarchar(128)),
    N''ROUTE'',
    NULL,
    NULL,
    rt.address,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.routes AS rt
WHERE rt.name IS NOT NULL
  AND (
        rt.name <> N''AutoCreatedLocal''
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR rt.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR rt.address COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_queue nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    SCHEMA_NAME(q.schema_id),
    q.name,
    CAST(NULL AS nvarchar(128)),
    N''SQ'',
    NULL,
    NULL,
    NULL,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.service_queues AS q
WHERE q.name IS NOT NULL
  AND (
        q.is_ms_shipped = 0
        OR @include_system = 1
        OR @pattern IS NOT NULL
      )
  AND (
        @pattern IS NULL
        OR q.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_ddl nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    tr.name,
    CAST(NULL AS nvarchar(128)),
    N''DDL_TRIGGER'',
    NULL,
    NULL,
    ev.events,
    CASE
        WHEN @pattern IS NULL THEN N''catalog''
        WHEN tr.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        ELSE N''definition''
    END,
    mod.definition
FROM sys.triggers AS tr
LEFT JOIN sys.sql_modules AS mod
    ON mod.object_id = tr.object_id
OUTER APPLY (
    SELECT STUFF((
        SELECT N'', '' + te.type_desc
        FROM sys.trigger_events AS te
        WHERE te.object_id = tr.object_id
        ORDER BY te.type_desc
        FOR XML PATH(N''''), TYPE
    ).value(N''.'', N''nvarchar(4000)'') COLLATE DATABASE_DEFAULT, 1, 2, N'''') AS events
) AS ev
WHERE tr.parent_class = 0
  AND tr.name IS NOT NULL
  AND (@include_system = 1 OR tr.is_ms_shipped = 0)
  AND (
        @pattern IS NULL
        OR tr.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR mod.definition COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_plan nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    pg.name,
    CAST(NULL AS nvarchar(128)),
    N''PG'',
    NULL,
    NULL,
    pg.scope_type_desc,
    CASE
        WHEN @pattern IS NULL THEN N''catalog''
        WHEN pg.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        ELSE N''definition''
    END,
    pg.hints
FROM sys.plan_guides AS pg
WHERE pg.name IS NOT NULL
  AND (
        @pattern IS NULL
        OR pg.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR pg.query_text COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR pg.hints COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';

        DECLARE @q_user nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    NULL,
    princ.name,
    CASE princ.type
        WHEN N''S'' THEN N''SQL user''
        WHEN N''U'' THEN N''Windows user''
        WHEN N''G'' THEN N''Windows group''
        WHEN N''C'' THEN N''Certificate-mapped user''
        WHEN N''K'' THEN N''Asymmetric-key-mapped user''
        WHEN N''E'' THEN N''External user''
        WHEN N''X'' THEN N''External group''
        WHEN N''R'' THEN N''Database role''
        WHEN N''A'' THEN N''Application role''
        ELSE N''Database principal''
    END,
    CASE princ.type
        WHEN N''S'' THEN N''SQL_USER''
        WHEN N''U'' THEN N''WINDOWS_USER''
        WHEN N''G'' THEN N''WINDOWS_GROUP''
        WHEN N''C'' THEN N''CERTIFICATE_MAPPED_USER''
        WHEN N''K'' THEN N''ASYMMETRIC_KEY_MAPPED_USER''
        WHEN N''E'' THEN N''EXTERNAL_USER''
        WHEN N''X'' THEN N''EXTERNAL_GROUP''
        WHEN N''R'' THEN N''DATABASE_ROLE''
        WHEN N''A'' THEN N''APPLICATION_ROLE''
        ELSE N''DATABASE_PRINCIPAL''
    END,
    NULL,
    NULL,
    LEFT(
        CASE WHEN sp.name IS NOT NULL THEN N''login '' + sp.name + N''; '' ELSE N'''' END
        + N''roles: ''
        + ISNULL(STUFF((
            SELECT N'', '' + role_princ.name
            FROM sys.database_role_members AS rm
            INNER JOIN sys.database_principals AS role_princ
                ON role_princ.principal_id = rm.role_principal_id
            WHERE rm.member_principal_id = princ.principal_id
            ORDER BY role_princ.name
            FOR XML PATH(N''''), TYPE
        ).value(N''.'', N''nvarchar(4000)'') COLLATE DATABASE_DEFAULT, 1, 2, N''''), N''(none)'')
    , 4000),
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.database_principals AS princ
LEFT JOIN sys.server_principals AS sp
    ON sp.sid = princ.sid
WHERE princ.name IS NOT NULL
  AND princ.type IN (N''S'', N''U'', N''G'', N''C'', N''K'', N''E'', N''X'', N''R'', N''A'')
  AND (
        @pattern IS NULL
        OR princ.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      )
  AND (
        @include_system = 1
        OR @pattern IS NOT NULL
        OR (
            princ.is_fixed_role = 0
            AND princ.principal_id > 4
            AND princ.name NOT IN (N''public'', N''dbo'', N''guest'', N''INFORMATION_SCHEMA'', N''sys'')
        )
      );';

        DECLARE @q_permission nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    princ.name,
    N''Permission'',
    N''PERMISSION'',
    sch.name,
    CASE perm.class
        WHEN 0 THEN DB_NAME()
        WHEN 1 THEN OBJECT_NAME(perm.major_id)
        WHEN 3 THEN SCHEMA_NAME(perm.major_id)
        WHEN 4 THEN USER_NAME(perm.major_id)
        ELSE COALESCE(OBJECT_NAME(perm.major_id), SCHEMA_NAME(perm.major_id))
    END,
    LEFT(
        perm.state_desc COLLATE DATABASE_DEFAULT + N'' '' + perm.permission_name COLLATE DATABASE_DEFAULT
        + CASE
            WHEN col.name IS NOT NULL THEN N'' ('' + col.name COLLATE DATABASE_DEFAULT + N'')''
            ELSE N''''
          END
    , 4000),
    CASE
        WHEN @pattern IS NULL THEN N''catalog''
        WHEN princ.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        WHEN COALESCE(OBJECT_NAME(perm.major_id), SCHEMA_NAME(perm.major_id), N'''') COLLATE DATABASE_DEFAULT
             LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''securable''
        WHEN perm.permission_name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''permission''
        ELSE N''name''
    END,
    NULL
FROM sys.database_permissions AS perm
INNER JOIN sys.database_principals AS princ
    ON princ.principal_id = perm.grantee_principal_id
LEFT JOIN sys.objects AS obj
    ON perm.class = 1
   AND obj.object_id = perm.major_id
LEFT JOIN sys.schemas AS sch
    ON sch.schema_id = CASE WHEN perm.class = 3 THEN perm.major_id ELSE obj.schema_id END
LEFT JOIN sys.columns AS col
    ON perm.class = 1
   AND col.object_id = perm.major_id
   AND col.column_id = perm.minor_id
   AND perm.minor_id > 0
WHERE perm.permission_name IS NOT NULL
  AND (
        (
            @permission_mode = 1
            AND (
                @pattern IS NULL
                OR princ.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
            )
        )
        OR (
            @permission_mode = 2
            AND (
                @pattern IS NULL
                OR princ.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
                OR perm.permission_name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
                OR COALESCE(OBJECT_NAME(perm.major_id), SCHEMA_NAME(perm.major_id), N'''') COLLATE DATABASE_DEFAULT
                   LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
            )
        )
      )
  AND (
        @include_system = 1
        OR @pattern IS NOT NULL
        OR (
            princ.is_fixed_role = 0
            AND princ.principal_id > 4
            AND princ.name NOT IN (N''public'', N''dbo'', N''guest'', N''INFORMATION_SCHEMA'', N''sys'')
        )
      );';

        DECLARE @q_parameter nvarchar(max) = N'
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, parent_kind, detail, match_on, definition
)
SELECT
    @database_name,
    sch.name,
    CASE WHEN prm.parameter_id = 0 OR prm.name = N'''' THEN N''(return)'' ELSE prm.name END,
    CASE
        WHEN prm.parameter_id = 0 THEN N''Return value''
        WHEN prm.is_output = 1 THEN N''Output parameter''
        ELSE N''Input parameter''
    END,
    CASE
        WHEN prm.parameter_id = 0 THEN N''RETURN_VALUE''
        WHEN prm.is_output = 1 THEN N''OUTPUT_PARAMETER''
        ELSE N''INPUT_PARAMETER''
    END,
    sch.name,
    obj.name,
    CASE
        WHEN obj.type IN (N''FN'', N''IF'', N''TF'', N''FS'', N''FT'', N''AF'') THEN N''FUNCTION''
        ELSE N''PROCEDURE''
    END,
    LEFT(
        CASE
            WHEN ut.is_table_type = 1 THEN ISNULL(tsch.name + N''.'', N'''') + ut.name
            WHEN ut.user_type_id <> ut.system_type_id THEN ISNULL(tsch.name + N''.'', N'''') + ut.name + N'' ('' + fmt.formatted + N'')''
            ELSE fmt.formatted
        END
        + CASE
            WHEN prm.parameter_id = 0 THEN N'' return''
            WHEN prm.is_output = 1 THEN N'' output''
            ELSE N'' input''
          END
    , 4000),
    CASE
        WHEN @pattern IS NOT NULL
         AND prm.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        WHEN @pattern IS NOT NULL
         AND obj.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''parent''
        ELSE N''data_type''
    END,
    NULL
FROM sys.parameters AS prm
INNER JOIN sys.objects AS obj
    ON obj.object_id = prm.object_id
INNER JOIN sys.schemas AS sch
    ON sch.schema_id = obj.schema_id
INNER JOIN sys.types AS ut
    ON ut.user_type_id = prm.user_type_id
LEFT JOIN sys.types AS bt
    ON bt.user_type_id = ut.system_type_id
   AND ut.is_table_type = 0
LEFT JOIN sys.schemas AS tsch
    ON tsch.schema_id = ut.schema_id
   AND (ut.user_type_id <> ut.system_type_id OR ut.is_table_type = 1)
CROSS APPLY (
    SELECT CASE
        WHEN bt.name IN (N''varchar'', N''char'', N''varbinary'', N''binary'')
            THEN bt.name + N''('' + CASE WHEN prm.max_length = -1 THEN N''max'' ELSE CONVERT(nvarchar(10), prm.max_length) END + N'')''
        WHEN bt.name IN (N''nvarchar'', N''nchar'')
            THEN bt.name + N''('' + CASE WHEN prm.max_length = -1 THEN N''max'' ELSE CONVERT(nvarchar(10), prm.max_length / 2) END + N'')''
        WHEN bt.name IN (N''decimal'', N''numeric'')
            THEN bt.name + N''('' + CONVERT(nvarchar(10), prm.precision) + N'','' + CONVERT(nvarchar(10), prm.scale) + N'')''
        WHEN bt.name IN (N''datetime2'', N''datetimeoffset'', N''time'')
            THEN bt.name + N''('' + CONVERT(nvarchar(10), prm.scale) + N'')''
        ELSE bt.name
    END AS formatted
) AS fmt
WHERE obj.type IN (N''P'', N''PC'', N''FN'', N''IF'', N''TF'', N''FS'', N''FT'', N''AF'', N''X'', N''RF'')
  AND (@include_system = 1 OR obj.is_ms_shipped = 0)
  AND (
        @pattern IS NULL
        OR prm.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR obj.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      )
  AND EXISTS (
        SELECT 1
        FROM #fdo_coltypes AS ct
        WHERE (
                LOWER(ut.name) COLLATE Latin1_General_CI_AS = ct.base_name COLLATE Latin1_General_CI_AS
                OR LOWER(bt.name) COLLATE Latin1_General_CI_AS = ct.base_name COLLATE Latin1_General_CI_AS
                OR (
                    ct.base_name COLLATE Latin1_General_CI_AS IN (N''decimal'' COLLATE Latin1_General_CI_AS, N''numeric'' COLLATE Latin1_General_CI_AS)
                    AND LOWER(bt.name) COLLATE Latin1_General_CI_AS IN (N''decimal'' COLLATE Latin1_General_CI_AS, N''numeric'' COLLATE Latin1_General_CI_AS)
                )
              )
          AND (
                ct.match_kind COLLATE Latin1_General_CI_AS = N''any'' COLLATE Latin1_General_CI_AS
                OR (
                    ct.match_kind COLLATE Latin1_General_CI_AS = N''char'' COLLATE Latin1_General_CI_AS
                    AND (
                        (ct.length_value = -1 AND prm.max_length = -1)
                        OR (
                            ct.length_value > 0
                            AND prm.max_length = CASE
                                WHEN LOWER(bt.name) COLLATE Latin1_General_CI_AS IN (N''nvarchar'' COLLATE Latin1_General_CI_AS, N''nchar'' COLLATE Latin1_General_CI_AS) THEN ct.length_value * 2
                                ELSE ct.length_value
                            END
                        )
                    )
                )
                OR (
                    ct.match_kind COLLATE Latin1_General_CI_AS = N''decimal'' COLLATE Latin1_General_CI_AS
                    AND prm.precision = ct.precision_value
                    AND (ct.scale_value IS NULL OR prm.scale = ct.scale_value)
                )
                OR (
                    ct.match_kind COLLATE Latin1_General_CI_AS = N''scale'' COLLATE Latin1_General_CI_AS
                    AND prm.scale = ct.scale_value
                )
                OR (
                    ct.match_kind COLLATE Latin1_General_CI_AS = N''precision'' COLLATE Latin1_General_CI_AS
                    AND prm.precision = ct.precision_value
                )
              )
      );';

        SET @db = NULL;
        SELECT TOP (1) @db = database_name
        FROM #fdo_dbs
        ORDER BY database_name;

        WHILE @db IS NOT NULL
        BEGIN
            IF @do_generic = 1
            BEGIN
                SET @category = N'objects in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_generic;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_column = 1
            BEGIN
                SET @category = N'columns in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_column;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_parameter = 1
            BEGIN
                SET @category = N'parameters in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_parameter;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_index = 1
            BEGIN
                SET @category = N'indexes in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_index;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_statistic = 1
            BEGIN
                SET @category = N'statistics in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_statistic;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_schema = 1
            BEGIN
                SET @category = N'schemas in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_schema;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_alias = 1
            BEGIN
                SET @category = N'alias types in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_alias;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_xml = 1
            BEGIN
                SET @category = N'XML schema collections in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_xml;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_assembly = 1
            BEGIN
                SET @category = N'assemblies in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_assembly;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_pf = 1
            BEGIN
                SET @category = N'partition functions in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_pf;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_ps = 1
            BEGIN
                SET @category = N'partition schemes in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_ps;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_ft_catalog = 1
            BEGIN
                SET @category = N'full-text catalogs in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_ft_catalog;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_ft_index = 1
            BEGIN
                SET @category = N'full-text indexes in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_ft_index;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_msg = 1
            BEGIN
                SET @category = N'message types in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_msg;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_contract = 1
            BEGIN
                SET @category = N'contracts in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_contract;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_service = 1
            BEGIN
                SET @category = N'services in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_service;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_route = 1
            BEGIN
                SET @category = N'routes in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_route;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_queue = 1
            BEGIN
                SET @category = N'queues in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_queue;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_ddl = 1
            BEGIN
                SET @category = N'database DDL triggers in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_ddl;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_plan = 1
            BEGIN
                SET @category = N'plan guides in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_plan;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @do_user = 1
            BEGIN
                SET @category = N'principals in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_user;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            IF @permission_mode > 0
            BEGIN
                SET @category = N'permissions in ' + @db;
                SET @stmt = N'USE ' + QUOTENAME(@db) + N';' + @q_permission;
                EXEC sys.sp_executesql @stmt, @params, @db, @pattern, @include_system, @has_type_filter, @has_coltype, @permission_mode;
            END;

            SET @next = NULL;
            SELECT TOP (1) @next = database_name
            FROM #fdo_dbs
            WHERE database_name > @db
            ORDER BY database_name;

            SET @db = @next;
        END;

        IF @do_job = 1
        BEGIN
            SET @category = N'SQL Agent jobs';
            SET @stmt = N'USE msdb;
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    N''msdb'',
    NULL,
    job.name,
    N''SQL Agent job'',
    N''JOB'',
    NULL,
    step.step_name,
    LEFT(
        CASE WHEN job.enabled = 1 THEN N''enabled'' ELSE N''disabled'' END
        + CASE WHEN step.step_id IS NOT NULL THEN N''; step '' + CONVERT(nvarchar(10), step.step_id) ELSE N'''' END
    , 4000),
    CASE
        WHEN @pattern IS NULL THEN N''catalog''
        WHEN job.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        WHEN step.step_name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''step_name''
        ELSE N''command''
    END,
    step.command
FROM msdb.dbo.sysjobs AS job
LEFT JOIN msdb.dbo.sysjobsteps AS step
    ON step.job_id = job.job_id
WHERE @pattern IS NULL
   OR job.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
   OR step.step_name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
   OR step.command COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'';';
            EXEC sys.sp_executesql @stmt, N'@pattern nvarchar(max)', @pattern;
        END;

        IF @include_server = 1 AND @do_server_trigger = 1
        BEGIN
            SET @category = N'server DDL triggers';
            SET @stmt = N'USE master;
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    CAST(NULL AS nvarchar(256)),
    NULL,
    tr.name,
    CAST(NULL AS nvarchar(128)),
    N''SERVER_TRIGGER'',
    NULL,
    NULL,
    ev.events,
    CASE
        WHEN @pattern IS NULL THEN N''catalog''
        WHEN tr.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\'' THEN N''name''
        ELSE N''definition''
    END,
    mod.definition
FROM sys.server_triggers AS tr
LEFT JOIN sys.server_sql_modules AS mod
    ON mod.object_id = tr.object_id
OUTER APPLY (
    SELECT STUFF((
        SELECT N'', '' + te.type_desc
        FROM sys.server_trigger_events AS te
        WHERE te.object_id = tr.object_id
        ORDER BY te.type_desc
        FOR XML PATH(N''''), TYPE
    ).value(N''.'', N''nvarchar(4000)'') COLLATE DATABASE_DEFAULT, 1, 2, N'''') AS events
) AS ev
WHERE tr.name IS NOT NULL
  AND (@include_system = 1 OR tr.is_ms_shipped = 0)
  AND (
        @pattern IS NULL
        OR tr.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
        OR mod.definition COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      );';
            EXEC sys.sp_executesql @stmt, N'@pattern nvarchar(max), @include_system bit', @pattern, @include_system;
        END;

        IF @include_server = 1 AND @do_user = 1
        BEGIN
            SET @category = N'server principals';
            SET @stmt = N'USE master;
INSERT INTO #fdo_results (
    database_name, schema_name, object_name, object_type, type_code,
    parent_schema, parent_name, detail, match_on, definition
)
SELECT
    CAST(NULL AS nvarchar(256)),
    NULL,
    sp.name,
    CASE sp.type
        WHEN N''S'' THEN N''SQL login''
        WHEN N''U'' THEN N''Windows login''
        WHEN N''G'' THEN N''Windows group''
        WHEN N''C'' THEN N''Certificate-mapped login''
        WHEN N''K'' THEN N''Asymmetric-key-mapped login''
        WHEN N''E'' THEN N''External login''
        WHEN N''X'' THEN N''External group''
        WHEN N''R'' THEN N''Server role''
        ELSE N''Server principal''
    END,
    CASE sp.type
        WHEN N''S'' THEN N''SQL_LOGIN''
        WHEN N''U'' THEN N''WINDOWS_LOGIN''
        WHEN N''G'' THEN N''WINDOWS_GROUP''
        WHEN N''C'' THEN N''CERTIFICATE_MAPPED_LOGIN''
        WHEN N''K'' THEN N''ASYMMETRIC_KEY_MAPPED_LOGIN''
        WHEN N''E'' THEN N''EXTERNAL_LOGIN''
        WHEN N''X'' THEN N''EXTERNAL_GROUP''
        WHEN N''R'' THEN N''SERVER_ROLE''
        ELSE N''SERVER_PRINCIPAL''
    END,
    NULL,
    NULL,
    sp.type_desc,
    CASE WHEN @pattern IS NULL THEN N''catalog'' ELSE N''name'' END,
    NULL
FROM sys.server_principals AS sp
WHERE sp.name IS NOT NULL
  AND sp.type IN (N''S'', N''U'', N''G'', N''C'', N''K'', N''E'', N''X'', N''R'')
  AND (
        @pattern IS NULL
        OR sp.name COLLATE DATABASE_DEFAULT LIKE @pattern COLLATE DATABASE_DEFAULT ESCAPE N''\''
      )
  AND (
        @include_system = 1
        OR @pattern IS NOT NULL
        OR (
            sp.is_fixed_role = 0
            AND sp.name NOT LIKE N''##%''
            AND sp.name NOT LIKE N''NT SERVICE\%'' ESCAPE N''\''
            AND sp.name NOT LIKE N''NT AUTHORITY\%'' ESCAPE N''\''
            AND sp.name NOT IN (N''sa'', N''public'')
        )
      );';
            EXEC sys.sp_executesql @stmt, N'@pattern nvarchar(max), @include_system bit', @pattern, @include_system;
        END;

        BEGIN TRY
            IF DB_ID() <> @caller_db_id
                EXEC sys.sp_executesql @restore_sql;
        END TRY
        BEGIN CATCH
        END CATCH;

        UPDATE found
        SET object_type = known.friendly,
            type_code = known.stable
        FROM #fdo_results AS found
        CROSS APPLY (
            SELECT TOP (1)
                disp.friendly,
                disp.stable
            FROM @display AS disp
            WHERE disp.raw_code COLLATE Latin1_General_CI_AS = found.type_code COLLATE Latin1_General_CI_AS
        ) AS known
        WHERE found.object_type IS NULL;

        UPDATE #fdo_results
        SET object_type = N'Other (' + ISNULL(type_code, N'?') + N')'
        WHERE object_type IS NULL;

        SET @category = NULL;

        SELECT
            CASE type_code
                WHEN N'USER_TABLE' THEN N'TABLE'
                WHEN N'SYSTEM_TABLE' THEN N'TABLE'
                WHEN N'EXTERNAL_TABLE' THEN N'TABLE'
                WHEN N'INTERNAL_TABLE' THEN N'TABLE'
                WHEN N'VIEW' THEN N'VIEW'
                WHEN N'SQL_STORED_PROCEDURE' THEN N'PROCEDURE'
                WHEN N'CLR_STORED_PROCEDURE' THEN N'PROCEDURE'
                WHEN N'EXTENDED_STORED_PROCEDURE' THEN N'PROCEDURE'
                WHEN N'REPLICATION_FILTER_PROCEDURE' THEN N'PROCEDURE'
                WHEN N'SQL_SCALAR_FUNCTION' THEN N'FUNCTION'
                WHEN N'SQL_INLINE_TABLE_VALUED_FUNCTION' THEN N'FUNCTION'
                WHEN N'SQL_TABLE_VALUED_FUNCTION' THEN N'FUNCTION'
                WHEN N'CLR_SCALAR_FUNCTION' THEN N'FUNCTION'
                WHEN N'CLR_TABLE_VALUED_FUNCTION' THEN N'FUNCTION'
                WHEN N'AGGREGATE_FUNCTION' THEN N'FUNCTION'
                WHEN N'SQL_TRIGGER' THEN N'TRIGGER'
                WHEN N'CLR_TRIGGER' THEN N'TRIGGER'
                WHEN N'DATABASE_DDL_TRIGGER' THEN N'TRIGGER'
                WHEN N'SERVER_DDL_TRIGGER' THEN N'TRIGGER'
                WHEN N'SYNONYM' THEN N'SYNONYM'
                WHEN N'SEQUENCE_OBJECT' THEN N'SEQUENCE'
                WHEN N'TABLE_TYPE' THEN N'TYPE'
                WHEN N'ALIAS_TYPE' THEN N'TYPE'
                WHEN N'SCHEMA' THEN N'SCHEMA'
                WHEN N'INDEX' THEN N'INDEX'
                WHEN N'PRIMARY_KEY_CONSTRAINT' THEN N'CONSTRAINT'
                WHEN N'FOREIGN_KEY_CONSTRAINT' THEN N'CONSTRAINT'
                WHEN N'UNIQUE_CONSTRAINT' THEN N'CONSTRAINT'
                WHEN N'CHECK_CONSTRAINT' THEN N'CONSTRAINT'
                WHEN N'DEFAULT_CONSTRAINT' THEN N'CONSTRAINT'
                WHEN N'EDGE_CONSTRAINT' THEN N'CONSTRAINT'
                WHEN N'STATISTIC' THEN N'STATISTIC'
                WHEN N'STATS_TREE' THEN N'STATISTIC'
                WHEN N'XML_SCHEMA_COLLECTION' THEN N'XML_SCHEMA'
                WHEN N'ASSEMBLY' THEN N'ASSEMBLY'
                WHEN N'PARTITION_FUNCTION' THEN N'PARTITION'
                WHEN N'PARTITION_SCHEME' THEN N'PARTITION'
                WHEN N'FULLTEXT_CATALOG' THEN N'FULLTEXT'
                WHEN N'FULLTEXT_INDEX' THEN N'FULLTEXT'
                WHEN N'MESSAGE_TYPE' THEN N'BROKER'
                WHEN N'SERVICE_CONTRACT' THEN N'BROKER'
                WHEN N'SERVICE' THEN N'BROKER'
                WHEN N'SERVICE_QUEUE' THEN N'BROKER'
                WHEN N'ROUTE' THEN N'BROKER'
                WHEN N'PLAN_GUIDE' THEN N'PLAN_GUIDE'
                WHEN N'RULE' THEN N'RULE'
                WHEN N'COLUMN' THEN N'COLUMN'
                WHEN N'TABLE_COLUMN' THEN N'COLUMN'
                WHEN N'VIEW_COLUMN' THEN N'COLUMN'
                WHEN N'TABLE_TYPE_COLUMN' THEN N'COLUMN'
                WHEN N'FUNCTION_COLUMN' THEN N'COLUMN'
                WHEN N'INPUT_PARAMETER' THEN N'PARAMETER'
                WHEN N'OUTPUT_PARAMETER' THEN N'PARAMETER'
                WHEN N'RETURN_VALUE' THEN N'PARAMETER'
                WHEN N'JOB' THEN N'JOB'
                WHEN N'PERMISSION' THEN N'PERMISSION'
                WHEN N'SQL_USER' THEN N'USER'
                WHEN N'WINDOWS_USER' THEN N'USER'
                WHEN N'WINDOWS_GROUP' THEN N'USER'
                WHEN N'CERTIFICATE_MAPPED_USER' THEN N'USER'
                WHEN N'ASYMMETRIC_KEY_MAPPED_USER' THEN N'USER'
                WHEN N'EXTERNAL_USER' THEN N'USER'
                WHEN N'EXTERNAL_GROUP' THEN N'USER'
                WHEN N'DATABASE_PRINCIPAL' THEN N'USER'
                WHEN N'SQL_LOGIN' THEN N'USER'
                WHEN N'WINDOWS_LOGIN' THEN N'USER'
                WHEN N'CERTIFICATE_MAPPED_LOGIN' THEN N'USER'
                WHEN N'ASYMMETRIC_KEY_MAPPED_LOGIN' THEN N'USER'
                WHEN N'EXTERNAL_LOGIN' THEN N'USER'
                WHEN N'SERVER_PRINCIPAL' THEN N'USER'
                WHEN N'DATABASE_ROLE' THEN N'ROLE'
                WHEN N'APPLICATION_ROLE' THEN N'ROLE'
                WHEN N'SERVER_ROLE' THEN N'ROLE'
                ELSE N'OTHER'
            END AS result_kind,
            database_name,
            schema_name,
            object_name,
            object_type,
            type_code,
            parent_schema,
            parent_name,
            parent_kind,
            detail,
            match_on,
            definition
        FROM #fdo_results
        ORDER BY
            result_kind,
            database_name,
            object_type,
            schema_name,
            parent_name,
            object_name,
            match_on;
    END TRY
    BEGIN CATCH
        BEGIN TRY
            IF DB_ID() <> @caller_db_id
                EXEC sys.sp_executesql @restore_sql;
        END TRY
        BEGIN CATCH
        END CATCH;

        IF @prev_nocount = 0
            SET NOCOUNT OFF;

        IF @prev_xact = 0
            SET XACT_ABORT OFF;

        SET @err = LEFT(
            N'sp_FindDbObject failed'
            + CASE WHEN @category IS NULL THEN N'' ELSE N' while searching ' + @category END
            + N': ' + ERROR_MESSAGE(),
            2048);

        THROW 50010, @err, 1;
    END CATCH;

    BEGIN TRY
        IF DB_ID() <> @caller_db_id
            EXEC sys.sp_executesql @restore_sql;
    END TRY
    BEGIN CATCH
    END CATCH;

    IF @prev_nocount = 0
        SET NOCOUNT OFF;

    IF @prev_xact = 0
        SET XACT_ABORT OFF;
END;
GO
