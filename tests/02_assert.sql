/*
    Run every row in fdo_main.dbo.fdo_manifest and the negative cases.
    Exits with an error if any assertion fails.
*/
SET NOCOUNT ON;
SET XACT_ABORT OFF;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

USE master;
GO

IF DB_ID(N'fdo_main') IS NULL
    THROW 50901, N'fdo_main does not exist. Run tests/01_setup.sql first.', 1;

CREATE TABLE #actual (
    result_kind nvarchar(40) NULL,
    database_name nvarchar(256) NULL,
    schema_name nvarchar(256) NULL,
    object_name nvarchar(256) NULL,
    object_type nvarchar(256) NULL,
    type_code nvarchar(128) NULL,
    parent_schema nvarchar(256) NULL,
    parent_name nvarchar(256) NULL,
    parent_kind nvarchar(40) NULL,
    detail nvarchar(4000) NULL,
    match_on nvarchar(40) NULL,
    definition nvarchar(max) NULL
);

CREATE TABLE #failures (
    test_name nvarchar(200) NOT NULL,
    detail nvarchar(2000) NOT NULL
);

CREATE TABLE #grp (
    group_id int IDENTITY(1, 1) NOT NULL PRIMARY KEY,
    search_value nvarchar(2000) NULL,
    empty_search bit NOT NULL,
    pass_method nvarchar(400) NULL,
    pass_metod nvarchar(400) NULL,
    omit_methods bit NOT NULL,
    object_type_filter nvarchar(400) NULL,
    column_type_filter nvarchar(400) NULL,
    search_database nvarchar(4000) NULL,
    include_system bit NOT NULL
);

INSERT INTO #grp (
    search_value, empty_search, pass_method, pass_metod, omit_methods,
    object_type_filter, column_type_filter, search_database, include_system
)
SELECT DISTINCT
    search_value, empty_search, pass_method, pass_metod, omit_methods,
    object_type_filter, column_type_filter, search_database, include_system
FROM fdo_main.dbo.fdo_manifest;

DECLARE @group_id int = 0;
DECLARE @search_value nvarchar(2000);
DECLARE @empty_search bit;
DECLARE @pass_method nvarchar(400);
DECLARE @pass_metod nvarchar(400);
DECLARE @omit_methods bit;
DECLARE @object_type_filter nvarchar(400);
DECLARE @column_type_filter nvarchar(400);
DECLARE @search_database nvarchar(4000);
DECLARE @include_system bit;
DECLARE @sample nvarchar(200);
DECLARE @exec_error nvarchar(2000);
DECLARE @ran int = 0;

WHILE 1 = 1
BEGIN
    SELECT TOP (1)
        @group_id = group_id,
        @search_value = CASE WHEN empty_search = 1 THEN N'' ELSE search_value END,
        @empty_search = empty_search,
        @pass_method = pass_method,
        @pass_metod = pass_metod,
        @omit_methods = omit_methods,
        @object_type_filter = object_type_filter,
        @column_type_filter = column_type_filter,
        @search_database = search_database,
        @include_system = include_system
    FROM #grp
    WHERE group_id > @group_id
    ORDER BY group_id;

    IF @@ROWCOUNT = 0
        BREAK;

    SET @ran = @ran + 1;
    SELECT TOP (1) @sample = test_name
    FROM fdo_main.dbo.fdo_manifest AS m
    WHERE (m.search_value = @search_value OR (m.search_value IS NULL AND @search_value IS NULL) OR (@empty_search = 1 AND m.empty_search = 1 AND m.search_value IS NULL))
      AND m.empty_search = @empty_search
      AND (m.pass_method = @pass_method OR (m.pass_method IS NULL AND @pass_method IS NULL))
      AND (m.pass_metod = @pass_metod OR (m.pass_metod IS NULL AND @pass_metod IS NULL))
      AND m.omit_methods = @omit_methods
      AND (m.object_type_filter = @object_type_filter OR (m.object_type_filter IS NULL AND @object_type_filter IS NULL))
      AND (m.column_type_filter = @column_type_filter OR (m.column_type_filter IS NULL AND @column_type_filter IS NULL))
      AND (m.search_database = @search_database OR (m.search_database IS NULL AND @search_database IS NULL))
      AND m.include_system = @include_system;

    RAISERROR(N'[%d] %s', 0, 1, @ran, @sample) WITH NOWAIT;

    DELETE FROM #actual;
    SET @exec_error = NULL;

    BEGIN TRY
        IF @omit_methods = 1
        BEGIN
            INSERT INTO #actual (
                result_kind, database_name, schema_name, object_name, object_type, type_code,
                parent_schema, parent_name, parent_kind, detail, match_on, definition
            )
            EXEC dbo.sp_FindDbObject
                @search_text = @search_value,
                @search_object_type = @object_type_filter,
                @search_data_type = @column_type_filter,
                @database_list = @search_database,
                @include_system = @include_system;
        END
        ELSE IF @pass_method IS NOT NULL AND @pass_metod IS NOT NULL
        BEGIN
            INSERT INTO #actual (
                result_kind, database_name, schema_name, object_name, object_type, type_code,
                parent_schema, parent_name, parent_kind, detail, match_on, definition
            )
            EXEC dbo.sp_FindDbObject
                @search_text = @search_value,
                @search_method = @pass_method,
                @search_metod = @pass_metod,
                @search_object_type = @object_type_filter,
                @search_data_type = @column_type_filter,
                @database_list = @search_database,
                @include_system = @include_system;
        END
        ELSE IF @pass_method IS NOT NULL
        BEGIN
            INSERT INTO #actual (
                result_kind, database_name, schema_name, object_name, object_type, type_code,
                parent_schema, parent_name, parent_kind, detail, match_on, definition
            )
            EXEC dbo.sp_FindDbObject
                @search_text = @search_value,
                @search_method = @pass_method,
                @search_object_type = @object_type_filter,
                @search_data_type = @column_type_filter,
                @database_list = @search_database,
                @include_system = @include_system;
        END
        ELSE
        BEGIN
            INSERT INTO #actual (
                result_kind, database_name, schema_name, object_name, object_type, type_code,
                parent_schema, parent_name, parent_kind, detail, match_on, definition
            )
            EXEC dbo.sp_FindDbObject
                @search_text = @search_value,
                @search_metod = @pass_metod,
                @search_object_type = @object_type_filter,
                @search_data_type = @column_type_filter,
                @database_list = @search_database,
                @include_system = @include_system;
        END
    END TRY
    BEGIN CATCH
        SET @exec_error = ERROR_MESSAGE();
    END CATCH;

    INSERT INTO #failures (test_name, detail)
    SELECT
        m.test_name,
        CASE
            WHEN @exec_error IS NOT NULL THEN LEFT(N'Search failed: ' + @exec_error, 2000)
            WHEN m.absent = 1 AND counts.matched_rows <> 0 THEN LEFT(N'Expected no row, found ' + CONVERT(nvarchar(20), counts.matched_rows) + N'.', 2000)
            WHEN m.absent = 0 AND m.expect_count IS NOT NULL AND counts.matched_rows <> m.expect_count THEN LEFT(N'Expected ' + CONVERT(nvarchar(20), m.expect_count) + N' row(s), found ' + CONVERT(nvarchar(20), counts.matched_rows) + N'.', 2000)
            WHEN m.absent = 0 AND m.expect_count IS NULL AND counts.matched_rows < 1 THEN N'Expected a matching row and found none.'
            WHEN m.only_result_kind IS NOT NULL AND kinds.other_kinds > 0 THEN N'Expected only result_kind ' + m.only_result_kind + N'.'
            ELSE N'Assertion did not match.'
        END
    FROM fdo_main.dbo.fdo_manifest AS m
    CROSS APPLY (
        SELECT COUNT(*) AS other_kinds
        FROM #actual AS other_row
        WHERE m.only_result_kind IS NOT NULL
          AND (other_row.result_kind <> m.only_result_kind OR other_row.result_kind IS NULL)
    ) AS kinds
    CROSS APPLY (
        SELECT COUNT(*) AS matched_rows
        FROM #actual AS a
        WHERE (
                (m.expect_database_null = 1 AND a.database_name IS NULL)
                OR (
                    m.expect_database_null = 0
                    AND (m.expect_database IS NULL OR a.database_name = m.expect_database)
                )
              )
          AND (m.expect_schema IS NULL OR a.schema_name = m.expect_schema)
          AND (m.expect_object IS NULL OR a.object_name = m.expect_object)
          AND (m.expect_type IS NULL OR a.type_code = m.expect_type)
          AND (m.expect_kind IS NULL OR a.result_kind = m.expect_kind)
          AND (m.expect_object_type IS NULL OR a.object_type = m.expect_object_type)
          AND (m.expect_parent IS NULL OR a.parent_name = m.expect_parent)
          AND (m.expect_parent_kind IS NULL OR a.parent_kind = m.expect_parent_kind)
          AND (m.expect_match IS NULL OR a.match_on = m.expect_match)
          AND (m.expect_detail_like IS NULL OR a.detail LIKE m.expect_detail_like)
    ) AS counts
    WHERE (
            @exec_error IS NOT NULL
            OR (m.absent = 1 AND counts.matched_rows <> 0)
            OR (m.absent = 0 AND m.expect_count IS NOT NULL AND counts.matched_rows <> m.expect_count)
            OR (m.absent = 0 AND m.expect_count IS NULL AND counts.matched_rows < 1)
            OR (m.only_result_kind IS NOT NULL AND kinds.other_kinds > 0)
          )
      AND (m.search_value = (SELECT g.search_value FROM #grp AS g WHERE g.group_id = @group_id) OR (m.search_value IS NULL AND (SELECT g.search_value FROM #grp AS g WHERE g.group_id = @group_id) IS NULL))
      AND m.empty_search = @empty_search
      AND (m.pass_method = @pass_method OR (m.pass_method IS NULL AND @pass_method IS NULL))
      AND (m.pass_metod = @pass_metod OR (m.pass_metod IS NULL AND @pass_metod IS NULL))
      AND m.omit_methods = @omit_methods
      AND (m.object_type_filter = @object_type_filter OR (m.object_type_filter IS NULL AND @object_type_filter IS NULL))
      AND (m.column_type_filter = @column_type_filter OR (m.column_type_filter IS NULL AND @column_type_filter IS NULL))
      AND (m.search_database = @search_database OR (m.search_database IS NULL AND @search_database IS NULL))
      AND m.include_system = @include_system;
END;

PRINT N'Negative cases';

CREATE TABLE #help (
    section nvarchar(40) NOT NULL,
    item nvarchar(256) NULL,
    description nvarchar(max) NULL
);

DELETE FROM #help;

BEGIN TRY
    INSERT INTO #help (section, item, description)
    EXEC dbo.sp_FindDbObject @help = 1, @search_metod = NULL;
END TRY
BEGIN CATCH
    INSERT INTO #failures (test_name, detail)
    VALUES (N'help result', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

IF NOT EXISTS (SELECT 1 FROM #help WHERE item = N'@search_method')
    INSERT INTO #failures (test_name, detail) VALUES (N'help lists @search_method', N'Missing help row.');
IF NOT EXISTS (SELECT 1 FROM #help WHERE item = N'@search_metod')
    INSERT INTO #failures (test_name, detail) VALUES (N'help lists @search_metod', N'Missing help row.');
IF NOT EXISTS (SELECT 1 FROM #help WHERE item = N'@search_data_type')
    INSERT INTO #failures (test_name, detail) VALUES (N'help lists @search_data_type', N'Missing help row.');
IF NOT EXISTS (SELECT 1 FROM #help WHERE item = N'@search_text')
    INSERT INTO #failures (test_name, detail) VALUES (N'help lists @search_text', N'Missing help row.');
IF NOT EXISTS (SELECT 1 FROM #help WHERE description LIKE N'%@search_column_data_type%')
    INSERT INTO #failures (test_name, detail) VALUES (N'help documents the old data type alias', N'Missing deprecation note.');
IF NOT EXISTS (SELECT 1 FROM #help WHERE item = N'USER_TABLE')
    INSERT INTO #failures (test_name, detail) VALUES (N'help lists USER_TABLE', N'Missing help row.');
IF NOT EXISTS (SELECT 1 FROM #help WHERE item = N'result_kind')
    INSERT INTO #failures (test_name, detail) VALUES (N'help lists result_kind', N'Missing help row.');
IF NOT EXISTS (SELECT 1 FROM #help WHERE item = N'COLUMN' AND section = N'Result kind')
    INSERT INTO #failures (test_name, detail) VALUES (N'help lists COLUMN kind', N'Missing help row.');

BEGIN TRY
    EXEC dbo.sp_FindDbObject;
    INSERT INTO #failures (test_name, detail) VALUES (N'bare call does not list everything', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%@search_text%'
        INSERT INTO #failures (test_name, detail) VALUES (N'bare call does not list everything', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

DELETE FROM #actual;
BEGIN TRY
    INSERT INTO #actual (
        result_kind, database_name, schema_name, object_name, object_type, type_code,
        parent_schema, parent_name, parent_kind, detail, match_on, definition
    )
    EXEC dbo.sp_FindDbObject
        @search_column_data_type = N'smallmoney',
        @search_database = N'fdo_main';
END TRY
BEGIN CATCH
    INSERT INTO #failures (test_name, detail) VALUES (N'old data type alias', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

IF NOT EXISTS (
    SELECT 1 FROM #actual
    WHERE object_name = N'fdo_price' AND result_kind = N'COLUMN' AND parent_kind = N'TABLE' AND type_code = N'TABLE_COLUMN'
)
    INSERT INTO #failures (test_name, detail) VALUES (N'old data type alias finds the column', N'fdo_price was not labelled as a table column.');

IF NOT EXISTS (
    SELECT 1 FROM #actual
    WHERE object_name = N'@fdo_out_price' AND result_kind = N'PARAMETER' AND type_code = N'OUTPUT_PARAMETER' AND parent_kind = N'PROCEDURE'
)
    INSERT INTO #failures (test_name, detail) VALUES (N'old data type alias finds the parameter', N'@fdo_out_price was not returned.');

IF EXISTS (SELECT 1 FROM #actual WHERE result_kind IN (N'TABLE', N'JOB', N'VIEW'))
    INSERT INTO #failures (test_name, detail) VALUES (N'old data type alias does not list other objects', N'A non-usage row was returned.');

DELETE FROM #actual;
BEGIN TRY
    INSERT INTO #actual (
        result_kind, database_name, schema_name, object_name, object_type, type_code,
        parent_schema, parent_name, parent_kind, detail, match_on, definition
    )
    EXEC dbo.sp_FindDbObject
        @search_value = N'fdo_proc_main',
        @search_metod = N'object',
        @search_database = N'fdo_main';
END TRY
BEGIN CATCH
    INSERT INTO #failures (test_name, detail) VALUES (N'old search aliases', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

IF NOT EXISTS (
    SELECT 1 FROM #actual
    WHERE object_name = N'fdo_proc_main' AND result_kind = N'PROCEDURE'
)
    INSERT INTO #failures (test_name, detail) VALUES (N'old search aliases find the procedure', N'fdo_proc_main was not returned.');

DELETE FROM #actual;
BEGIN TRY
    INSERT INTO #actual (
        result_kind, database_name, schema_name, object_name, object_type, type_code,
        parent_schema, parent_name, parent_kind, detail, match_on, definition
    )
    EXEC dbo.sp_FindDbObject
        @search_text = N'fdo_proc_main',
        @search_value = N'fdo_name_that_does_not_exist',
        @search_method = N'object',
        @search_metod = N'job',
        @database_list = N'fdo_main',
        @search_database = N'fdo_other';
END TRY
BEGIN CATCH
    INSERT INTO #failures (test_name, detail) VALUES (N'new parameter names win', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

IF NOT EXISTS (
    SELECT 1 FROM #actual
    WHERE object_name = N'fdo_proc_main' AND result_kind = N'PROCEDURE' AND database_name = N'fdo_main'
)
    INSERT INTO #failures (test_name, detail) VALUES (N'new parameter names win', N'The current search text and database were ignored.');

IF EXISTS (
    SELECT 1 FROM #actual
    WHERE result_kind = N'JOB' OR database_name = N'fdo_other'
)
    INSERT INTO #failures (test_name, detail) VALUES (N'deprecated aliases lose when both are passed', N'An old parameter changed the result.');

DELETE FROM #actual;
BEGIN TRY
    INSERT INTO #actual (
        result_kind, database_name, schema_name, object_name, object_type, type_code,
        parent_schema, parent_name, parent_kind, detail, match_on, definition
    )
    EXEC dbo.sp_FindDbObject
        @search_data_type = N'smallmoney',
        @search_column_data_type = N'int',
        @database_list = N'fdo_main';
END TRY
BEGIN CATCH
    INSERT INTO #failures (test_name, detail) VALUES (N'new data type name wins', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

IF NOT EXISTS (
    SELECT 1 FROM #actual
    WHERE object_name = N'fdo_price' AND type_code = N'TABLE_COLUMN' AND database_name = N'fdo_main'
)
    INSERT INTO #failures (test_name, detail) VALUES (N'new data type name wins', N'The current data type was ignored.');

IF EXISTS (SELECT 1 FROM #actual WHERE object_name = N'@fdo_in_id')
    INSERT INTO #failures (test_name, detail) VALUES (N'deprecated data type alias loses', N'The old data type changed the result.');

BEGIN TRY
    EXEC dbo.sp_FindDbObject
        @search_method = N'column',
        @search_object_data_type = N'U',
        @search_database = N'fdo_main';
    INSERT INTO #failures (test_name, detail) VALUES (N'column method rejects object type', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%object%'
        INSERT INTO #failures (test_name, detail) VALUES (N'column method rejects object type', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

BEGIN TRY
    EXEC dbo.sp_FindDbObject @search_metod = NULL, @search_database = N'fdo_main';
    INSERT INTO #failures (test_name, detail) VALUES (N'null method errors', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%method%'
        INSERT INTO #failures (test_name, detail) VALUES (N'null method errors', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

BEGIN TRY
    EXEC dbo.sp_FindDbObject @search_method = N'not_a_method', @search_database = N'fdo_main';
    INSERT INTO #failures (test_name, detail) VALUES (N'unknown method errors', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%not_a_method%'
        INSERT INTO #failures (test_name, detail) VALUES (N'unknown method errors', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

BEGIN TRY
    EXEC dbo.sp_FindDbObject @search_method = N';;;', @search_database = N'fdo_main';
    INSERT INTO #failures (test_name, detail) VALUES (N'empty method errors', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%method%'
        INSERT INTO #failures (test_name, detail) VALUES (N'empty method errors', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

BEGIN TRY
    EXEC dbo.sp_FindDbObject
        @search_method = N'object',
        @search_object_data_type = N'NOT_A_TYPE',
        @search_database = N'fdo_main';
    INSERT INTO #failures (test_name, detail) VALUES (N'unknown object type errors', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%NOT_A_TYPE%'
        INSERT INTO #failures (test_name, detail) VALUES (N'unknown object type errors', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

BEGIN TRY
    EXEC dbo.sp_FindDbObject @search_method = N'object', @search_database = N'tempdb';
    INSERT INTO #failures (test_name, detail) VALUES (N'tempdb is rejected', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%tempdb%'
        INSERT INTO #failures (test_name, detail) VALUES (N'tempdb is rejected', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

BEGIN TRY
    EXEC dbo.sp_FindDbObject @search_method = N'object', @search_database = N'fdo_missing_db';
    INSERT INTO #failures (test_name, detail) VALUES (N'missing database errors', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%fdo_missing_db%'
        INSERT INTO #failures (test_name, detail) VALUES (N'missing database errors', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

BEGIN TRY
    EXEC dbo.sp_FindDbObject
        @search_method = N'object',
        @search_database = N'fdo_main''; DROP DATABASE fdo_main;--';
    INSERT INTO #failures (test_name, detail) VALUES (N'database text is not executed', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%not found%' AND ERROR_MESSAGE() NOT LIKE N'%Database%'
        INSERT INTO #failures (test_name, detail) VALUES (N'database text is not executed', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

IF DB_ID(N'fdo_main') IS NULL
    INSERT INTO #failures (test_name, detail) VALUES (N'database still exists after injection', N'fdo_main was dropped.');

IF OBJECT_ID(N'fdo_main.dbo.fdo_table_main') IS NULL
    INSERT INTO #failures (test_name, detail) VALUES (N'table still exists after injection', N'fdo_table_main was dropped.');

BEGIN TRY
    EXEC dbo.sp_FindDbObject
        @search_method = N'column',
        @search_column_data_type = N'nvarchar(',
        @search_database = N'fdo_main';
    INSERT INTO #failures (test_name, detail) VALUES (N'malformed column type errors', N'The call succeeded.');
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() NOT LIKE N'%nvarchar(%'
        INSERT INTO #failures (test_name, detail) VALUES (N'malformed column type errors', LEFT(ERROR_MESSAGE(), 2000));
END CATCH;

IF DB_NAME() <> N'master'
    INSERT INTO #failures (test_name, detail) VALUES (N'session database restored', N'Current database is ' + DB_NAME() + N'.');

IF (@@OPTIONS & 16384) = 16384
    INSERT INTO #failures (test_name, detail) VALUES (N'XACT_ABORT restored', N'XACT_ABORT stayed ON.');

IF (@@OPTIONS & 512) = 0
    INSERT INTO #failures (test_name, detail) VALUES (N'NOCOUNT restored', N'NOCOUNT was turned off.');

IF (
    SELECT transaction_isolation_level
    FROM sys.dm_exec_sessions
    WHERE session_id = @@SPID
) <> 2
    INSERT INTO #failures (test_name, detail) VALUES (N'isolation restored', N'Transaction isolation level changed.');

PRINT N'Feature log';
SELECT feature, status, detail
FROM fdo_main.dbo.fdo_feature_log
ORDER BY feature;

DECLARE @failed int = (SELECT COUNT(*) FROM #failures);
DECLARE @assertions int = (SELECT COUNT(*) FROM fdo_main.dbo.fdo_manifest);

IF @failed > 0
BEGIN
    SELECT test_name, detail
    FROM #failures
    ORDER BY test_name;

    DECLARE @msg nvarchar(200) = N'FAILED ' + CONVERT(nvarchar(20), @failed) + N' assertion(s) out of ' + CONVERT(nvarchar(20), @assertions) + N' manifest rows.';
    THROW 50900, @msg, 1;
END;

SELECT
    N'ALL TESTS PASSED' AS result,
    @assertions AS manifest_rows,
    @ran AS searches,
    CONVERT(nvarchar(40), SERVERPROPERTY(N'ProductVersion')) AS product_version;
GO
