/*
    Build two search databases (plus a case-sensitive database and a database
    whose name contains a closing bracket) and record the rows sp_FindDbObject
    must return. Optional features that this instance cannot create are logged
    in dbo.fdo_feature_log and are not asserted.
*/
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET ARITHABORT ON;

USE master;
GO

IF EXISTS (SELECT 1 FROM sys.server_triggers WHERE name = N'fdo_trg_server')
    DROP TRIGGER fdo_trg_server ON ALL SERVER;
GO

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = N'fdo_job_main')
    EXEC msdb.dbo.sp_delete_job @job_name = N'fdo_job_main', @delete_unused_schedule = 1;
GO

DECLARE @drop nvarchar(max);
DECLARE @name sysname;

DECLARE drop_cursor CURSOR LOCAL FAST_FORWARD FOR
    SELECT name
    FROM sys.databases
    WHERE name IN (N'fdo_main', N'fdo_other', N'fdo_cs', N'fdo_cs_smoke')
       OR name = N'fdo_weird]name';

OPEN drop_cursor;
FETCH NEXT FROM drop_cursor INTO @name;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @drop = N'ALTER DATABASE ' + QUOTENAME(@name) + N' SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE ' + QUOTENAME(@name) + N';';
    EXEC sys.sp_executesql @drop;
    FETCH NEXT FROM drop_cursor INTO @name;
END
CLOSE drop_cursor;
DEALLOCATE drop_cursor;
GO

IF SUSER_ID(N'fdo_login_main') IS NOT NULL
    DROP LOGIN fdo_login_main;
GO

CREATE DATABASE fdo_main;
CREATE DATABASE fdo_other;
CREATE DATABASE fdo_cs COLLATE Latin1_General_CS_AS;
CREATE DATABASE [fdo_weird]]name];
GO

ALTER DATABASE fdo_main SET COMPATIBILITY_LEVEL = 140;
ALTER DATABASE fdo_other SET COMPATIBILITY_LEVEL = 140;
ALTER DATABASE fdo_cs SET COMPATIBILITY_LEVEL = 140;
ALTER DATABASE [fdo_weird]]name] SET COMPATIBILITY_LEVEL = 140;
GO

IF (SELECT is_broker_enabled FROM sys.databases WHERE name = N'fdo_main') = 0
    ALTER DATABASE fdo_main SET ENABLE_BROKER;
GO

CREATE LOGIN fdo_login_main
    WITH PASSWORD = N'FindDbObj_Login_2017!',
         CHECK_POLICY = ON,
         CHECK_EXPIRATION = OFF;
GO

USE fdo_main;
GO

CREATE TABLE dbo.fdo_feature_log (
    feature nvarchar(128) NOT NULL PRIMARY KEY,
    status nvarchar(20) NOT NULL,
    detail nvarchar(2000) NULL
);
GO

INSERT INTO dbo.fdo_feature_log (feature, status, detail)
VALUES (
    N'server',
    N'info',
    CONVERT(nvarchar(40), SERVERPROPERTY(N'ProductVersion'))
        + N' / compat target 140 / '
        + CONVERT(nvarchar(128), SERVERPROPERTY(N'Edition'))
);
GO

CREATE TABLE dbo.fdo_manifest (
    test_id int IDENTITY(1, 1) NOT NULL PRIMARY KEY,
    test_name nvarchar(200) NOT NULL,
    search_value nvarchar(2000) NULL,
    empty_search bit NOT NULL CONSTRAINT DF_fdo_manifest_empty DEFAULT (0),
    pass_method nvarchar(400) NULL,
    pass_metod nvarchar(400) NULL,
    omit_methods bit NOT NULL CONSTRAINT DF_fdo_manifest_omit DEFAULT (0),
    object_type_filter nvarchar(400) NULL,
    column_type_filter nvarchar(400) NULL,
    search_database nvarchar(4000) NULL,
    include_system bit NOT NULL CONSTRAINT DF_fdo_manifest_sys DEFAULT (0),
    expect_database nvarchar(256) NULL,
    expect_database_null bit NOT NULL CONSTRAINT DF_fdo_manifest_dbnull DEFAULT (0),
    expect_schema nvarchar(256) NULL,
    expect_object nvarchar(256) NULL,
    expect_type nvarchar(128) NULL,
    expect_kind nvarchar(40) NULL,
    only_result_kind nvarchar(40) NULL,
    expect_object_type nvarchar(128) NULL,
    expect_parent nvarchar(256) NULL,
    expect_parent_kind nvarchar(40) NULL,
    expect_match nvarchar(40) NULL,
    expect_detail_like nvarchar(400) NULL,
    expect_count int NULL,
    absent bit NOT NULL CONSTRAINT DF_fdo_manifest_absent DEFAULT (0)
);
GO

CREATE PROCEDURE dbo.fdo_expect
    @test_name nvarchar(200),
    @search_value nvarchar(2000) = NULL,
    @empty_search bit = 0,
    @pass_method nvarchar(400) = NULL,
    @pass_metod nvarchar(400) = NULL,
    @omit_methods bit = 0,
    @object_type_filter nvarchar(400) = NULL,
    @column_type_filter nvarchar(400) = NULL,
    @search_database nvarchar(4000) = NULL,
    @include_system bit = 0,
    @expect_database nvarchar(256) = NULL,
    @expect_database_null bit = 0,
    @expect_schema nvarchar(256) = NULL,
    @expect_object nvarchar(256) = NULL,
    @expect_type nvarchar(128) = NULL,
    @expect_kind nvarchar(40) = NULL,
    @only_result_kind nvarchar(40) = NULL,
    @expect_object_type nvarchar(128) = NULL,
    @expect_parent nvarchar(256) = NULL,
    @expect_parent_kind nvarchar(40) = NULL,
    @expect_match nvarchar(40) = NULL,
    @expect_detail_like nvarchar(400) = NULL,
    @expect_count int = NULL,
    @absent bit = 0
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.fdo_manifest (
        test_name, search_value, empty_search, pass_method, pass_metod, omit_methods,
        object_type_filter, column_type_filter, search_database, include_system,
        expect_database, expect_database_null, expect_schema, expect_object, expect_type,
        expect_kind, only_result_kind, expect_object_type, expect_parent, expect_parent_kind, expect_match,
        expect_detail_like, expect_count, absent
    )
    VALUES (
        @test_name, @search_value, @empty_search, @pass_method, @pass_metod, @omit_methods,
        @object_type_filter, @column_type_filter, @search_database, @include_system,
        @expect_database, @expect_database_null, @expect_schema, @expect_object, @expect_type,
        @expect_kind, @only_result_kind, @expect_object_type, @expect_parent, @expect_parent_kind, @expect_match,
        @expect_detail_like, @expect_count, @absent
    );
END;
GO

CREATE SCHEMA fdo_schema_main AUTHORIZATION dbo;
GO

CREATE TYPE dbo.fdo_alias_int FROM int NOT NULL;
GO

CREATE TYPE dbo.fdo_table_type AS TABLE (
    fdo_tt_col int NOT NULL
);
GO

CREATE XML SCHEMA COLLECTION dbo.fdo_xml_schema AS
N'<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema">
  <xs:element name="fdo" type="xs:string"/>
</xs:schema>';
GO

CREATE SEQUENCE dbo.fdo_seq_main
    AS int
    START WITH 1
    INCREMENT BY 1;
GO

CREATE PARTITION FUNCTION fdo_pf_main (int)
    AS RANGE LEFT FOR VALUES (1, 100);
GO

CREATE PARTITION SCHEME fdo_ps_main
    AS PARTITION fdo_pf_main
    ALL TO ([PRIMARY]);
GO

CREATE TABLE dbo.fdo_table_main (
    fdo_id int NOT NULL,
    fdo_name nvarchar(50) NULL CONSTRAINT fdo_df_main DEFAULT (N'fdo_df_token'),
    fdo_amount decimal(10, 2) NULL,
    fdo_price smallmoney NULL,
    fdo_notes nvarchar(max) NULL,
    fdo_when datetime2(3) NULL,
    fdo_flag bit NOT NULL CONSTRAINT fdo_df_flag DEFAULT (1),
    fdo_alias dbo.fdo_alias_int NULL,
    fdo_code int NULL,
    [fdo_col%name] int NULL,
    fdo_computed AS (fdo_id + 135791357),
    CONSTRAINT fdo_pk_main PRIMARY KEY CLUSTERED (fdo_id),
    CONSTRAINT fdo_uq_main UNIQUE (fdo_code),
    CONSTRAINT fdo_ck_main CHECK (fdo_id <> 987654321)
);
GO

CREATE TABLE dbo.fdo_child (
    fdo_child_id int NOT NULL CONSTRAINT fdo_pk_child PRIMARY KEY,
    fdo_parent_id int NOT NULL,
    CONSTRAINT fdo_fk_main FOREIGN KEY (fdo_parent_id) REFERENCES dbo.fdo_table_main (fdo_id)
);
GO

CREATE TABLE dbo.fdo_holder (
    fdo_holder_id int NOT NULL CONSTRAINT fdo_pk_holder PRIMARY KEY,
    fdo_only_column_zzz int NULL,
    fdo_shared_token int NULL
);
GO

CREATE TABLE dbo.fdo_shared_token (
    fdo_shared_id int NOT NULL CONSTRAINT fdo_pk_shared PRIMARY KEY
);
GO

CREATE TABLE fdo_schema_main.fdo_schema_table (
    fdo_schema_col int NOT NULL CONSTRAINT fdo_pk_schema_table PRIMARY KEY
);
GO

CREATE TABLE dbo.fdo_part_table (
    fdo_part_id int NOT NULL,
    CONSTRAINT fdo_pk_part PRIMARY KEY CLUSTERED (fdo_part_id)
) ON fdo_ps_main (fdo_part_id);
GO

CREATE TABLE dbo.fdo_only_main (
    id int NOT NULL CONSTRAINT fdo_pk_only_main PRIMARY KEY
);
GO

CREATE TABLE dbo.fdo_CaseTable (
    id int NOT NULL CONSTRAINT fdo_pk_case_main PRIMARY KEY
);
GO

CREATE TABLE dbo.[fdo_brack]]et] (id int NOT NULL);
CREATE TABLE dbo.[fdo_quo'te] (id int NOT NULL);
CREATE TABLE dbo.[fdo_100%_off] (id int NOT NULL);
CREATE TABLE dbo.[fdo_100X_off] (id int NOT NULL);
CREATE TABLE dbo.[fdo_%literal] (id int NOT NULL);
CREATE TABLE dbo.[fdo space name] (id int NOT NULL);
CREATE TABLE dbo.[fdo_[odd]]] (id int NOT NULL);
GO

CREATE TABLE dbo.fdo_node (
    fdo_node_id int NOT NULL CONSTRAINT fdo_pk_node PRIMARY KEY
) AS NODE;
GO

CREATE TABLE dbo.fdo_edge (
    fdo_edge_id int NOT NULL CONSTRAINT fdo_pk_edge PRIMARY KEY
) AS EDGE;
GO

CREATE INDEX fdo_idx_main
    ON dbo.fdo_table_main (fdo_name)
    WHERE fdo_name IS NOT NULL;
GO

CREATE STATISTICS fdo_stat_main ON dbo.fdo_table_main (fdo_name);
GO

CREATE SYNONYM dbo.fdo_synonym_main FOR dbo.fdo_table_main;
GO

CREATE VIEW dbo.fdo_view_main
AS
SELECT fdo_id, fdo_name
FROM dbo.fdo_table_main;
GO

CREATE PROCEDURE dbo.fdo_proc_main
AS
BEGIN
    SET NOCOUNT ON;
    SELECT fdo_id FROM dbo.fdo_table_main;
END;
GO

CREATE PROCEDURE dbo.fdo_proc_body
AS
BEGIN
    SET NOCOUNT ON;
    /* fdo_module_token_body */
    SELECT 1;
END;
GO

CREATE PROCEDURE dbo.fdo_proc_params
    @fdo_in_id int,
    @fdo_out_price smallmoney OUTPUT,
    @fdo_tvp dbo.fdo_table_type READONLY
AS
BEGIN
    SET NOCOUNT ON;
END;
GO

CREATE FUNCTION dbo.fdo_fn_scalar (@n int)
RETURNS int
AS
BEGIN
    RETURN ISNULL(@n, 0) + 1;
END;
GO

CREATE FUNCTION dbo.fdo_fn_inline ()
RETURNS TABLE
AS
RETURN
    SELECT fdo_id
    FROM dbo.fdo_table_main;
GO

CREATE FUNCTION dbo.fdo_fn_tvf ()
RETURNS @rows TABLE (
    fdo_tvf_col int NOT NULL
)
AS
BEGIN
    INSERT INTO @rows (fdo_tvf_col) VALUES (1);
    RETURN;
END;
GO

CREATE TRIGGER dbo.fdo_trg_dml
ON dbo.fdo_table_main
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;
END;
GO

CREATE TRIGGER fdo_trg_ddl
ON DATABASE
FOR CREATE_TABLE
AS
BEGIN
    SET NOCOUNT ON;
    /* fdo_ddl_body_token */
END;
GO

CREATE MESSAGE TYPE fdo_msg_main VALIDATION = WELL_FORMED_XML;
CREATE CONTRACT fdo_contract_main (fdo_msg_main SENT BY INITIATOR);
CREATE QUEUE dbo.fdo_queue_main;
CREATE SERVICE fdo_service_main ON QUEUE dbo.fdo_queue_main (fdo_contract_main);
CREATE ROUTE fdo_route_main WITH SERVICE_NAME = N'fdo_service_main', ADDRESS = N'LOCAL';
GO

CREATE MASTER KEY ENCRYPTION BY PASSWORD = N'FindDbObj_Master_2017!';
CREATE CERTIFICATE fdo_cert_main
    WITH SUBJECT = N'fdo test certificate';
GO

CREATE USER fdo_cert_user FROM CERTIFICATE fdo_cert_main;
CREATE USER fdo_user_main WITHOUT LOGIN;
CREATE USER fdo_login_user FOR LOGIN fdo_login_main;
CREATE ROLE fdo_role_main;
CREATE APPLICATION ROLE fdo_approle_main
    WITH PASSWORD = N'FindDbObj_App_2017!',
         DEFAULT_SCHEMA = dbo;
GO

ALTER ROLE fdo_role_main ADD MEMBER fdo_user_main;
GRANT SELECT ON dbo.fdo_table_main TO fdo_user_main;
GRANT EXECUTE ON dbo.fdo_proc_main TO fdo_role_main;
GO

DECLARE @cjk nvarchar(128) = N'fdo_' + NCHAR(21517) + NCHAR(23383);
DECLARE @cafe nvarchar(128) = N'fdo_caf' + NCHAR(233);
DECLARE @sql nvarchar(max);

SET @sql = N'CREATE TABLE dbo.' + QUOTENAME(@cjk) + N' (id int NOT NULL);';
EXEC sys.sp_executesql @sql;
SET @sql = N'CREATE TABLE dbo.' + QUOTENAME(@cafe) + N' (id int NOT NULL);';
EXEC sys.sp_executesql @sql;
GO

USE fdo_other;
GO

CREATE TABLE dbo.fdo_only_other (
    fdo_other_id int NOT NULL CONSTRAINT fdo_pk_only_other PRIMARY KEY,
    fdo_other_col bigint NULL
);
GO

USE fdo_cs;
GO

CREATE TABLE dbo.fdo_CaseTable (
    id int NOT NULL CONSTRAINT fdo_pk_case_cs PRIMARY KEY
);
GO

USE [fdo_weird]]name];
GO

CREATE TABLE dbo.fdo_inside_weird (
    id int NOT NULL CONSTRAINT fdo_pk_inside_weird PRIMARY KEY
);
GO

USE master;
GO

EXEC msdb.dbo.sp_add_job
    @job_name = N'fdo_job_main',
    @enabled = 1,
    @description = N'fdo test job';
EXEC msdb.dbo.sp_add_jobstep
    @job_name = N'fdo_job_main',
    @step_name = N'fdo_step_main',
    @subsystem = N'TSQL',
    @command = N'SELECT 1; -- fdo_job_command_token',
    @database_name = N'fdo_main';
GO

CREATE TRIGGER fdo_trg_server
ON ALL SERVER
FOR CREATE_DATABASE
AS
BEGIN
    SET NOCOUNT ON;
    /* fdo_server_body_token */
END;
GO

USE fdo_main;
GO

/* Optional: full-text. The 2017 image often ships without the full-text engine. */
BEGIN TRY
    IF FULLTEXTSERVICEPROPERTY(N'IsFullTextInstalled') <> 1
        THROW 50000, N'Full-text engine is not installed on this instance.', 1;

    CREATE TABLE dbo.fdo_ft_table (
        fdo_ft_id int NOT NULL CONSTRAINT fdo_pk_ft PRIMARY KEY,
        fdo_ft_text nvarchar(200) NULL
    );
    CREATE FULLTEXT CATALOG fdo_ft_catalog AS DEFAULT;
    CREATE FULLTEXT INDEX ON dbo.fdo_ft_table (fdo_ft_text)
        KEY INDEX fdo_pk_ft
        ON fdo_ft_catalog;

    EXEC dbo.fdo_expect
        @test_name = N'full-text catalog by name',
        @search_value = N'fdo_ft_catalog',
        @pass_method = N'fulltext',
        @search_database = N'fdo_main',
        @expect_database = N'fdo_main',
        @expect_object = N'fdo_ft_catalog',
        @expect_kind = N'FULLTEXT', @expect_type = N'FULLTEXT_CATALOG',
        @expect_object_type = N'Full-text catalog',
        @expect_count = 1;
    EXEC dbo.fdo_expect
        @test_name = N'full-text index by catalog name',
        @search_value = N'fdo_ft_catalog',
        @pass_method = N'fulltext',
        @search_database = N'fdo_main',
        @expect_database = N'fdo_main',
        @expect_object = N'fdo_ft_catalog',
        @expect_kind = N'FULLTEXT', @expect_type = N'FULLTEXT_INDEX',
        @expect_parent = N'fdo_ft_table';

    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'fulltext', N'created', N'Catalog and index created.');
END TRY
BEGIN CATCH
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'fulltext', N'skipped', ERROR_MESSAGE());
END CATCH;
GO

/* Optional: plan guide and legacy rule. */
BEGIN TRY
    EXEC sys.sp_create_plan_guide
        @name = N'fdo_plan_main',
        @stmt = N'SELECT fdo_id FROM dbo.fdo_table_main',
        @type = N'SQL',
        @module_or_batch = NULL,
        @params = NULL,
        @hints = N'OPTION (RECOMPILE)';

    EXEC dbo.fdo_expect
        @test_name = N'plan guide by name',
        @search_value = N'fdo_plan_main',
        @pass_method = N'object',
        @search_database = N'fdo_main',
        @expect_database = N'fdo_main',
        @expect_object = N'fdo_plan_main',
        @expect_kind = N'PLAN_GUIDE', @expect_type = N'PLAN_GUIDE',
        @expect_object_type = N'Plan guide',
        @expect_count = 1;

    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'plan_guide', N'created', NULL);
END TRY
BEGIN CATCH
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'plan_guide', N'skipped', ERROR_MESSAGE());
END CATCH;
GO

BEGIN TRY
    EXEC (N'CREATE RULE dbo.fdo_rule_main AS @value > 0;');

    EXEC dbo.fdo_expect
        @test_name = N'rule by name',
        @search_value = N'fdo_rule_main',
        @pass_method = N'object',
        @object_type_filter = N'R',
        @search_database = N'fdo_main',
        @expect_database = N'fdo_main',
        @expect_schema = N'dbo',
        @expect_object = N'fdo_rule_main',
        @expect_kind = N'RULE', @expect_type = N'RULE',
        @expect_object_type = N'Rule',
        @expect_count = 1;

    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'rule', N'created', NULL);
END TRY
BEGIN CATCH
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'rule', N'skipped', ERROR_MESSAGE());
END CATCH;
GO

/* Optional: edge constraint (SQL Server 2019+). */
IF TRY_CAST(SERVERPROPERTY(N'ProductMajorVersion') AS int) >= 15
BEGIN
    BEGIN TRY
        EXEC (N'
            CREATE TABLE dbo.fdo_edge_constrained (
                CONSTRAINT fdo_ec_main CONNECTION (dbo.fdo_node TO dbo.fdo_node)
            ) AS EDGE;');

        EXEC dbo.fdo_expect
            @test_name = N'edge constraint by name',
            @search_value = N'fdo_ec_main',
            @pass_method = N'constraint',
            @search_database = N'fdo_main',
            @expect_database = N'fdo_main',
            @expect_object = N'fdo_ec_main',
            @expect_kind = N'CONSTRAINT', @expect_type = N'EDGE_CONSTRAINT',
            @expect_object_type = N'Edge constraint';

        INSERT INTO dbo.fdo_feature_log (feature, status, detail)
        VALUES (N'edge_constraint', N'created', NULL);
    END TRY
    BEGIN CATCH
        INSERT INTO dbo.fdo_feature_log (feature, status, detail)
        VALUES (N'edge_constraint', N'skipped', ERROR_MESSAGE());
    END CATCH;
END
ELSE
BEGIN
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'edge_constraint', N'skipped', N'Edge constraints require SQL Server 2019 or later.');
END;
GO

/* Optional: columnstore index, when the edition allows it. */
BEGIN TRY
    CREATE NONCLUSTERED COLUMNSTORE INDEX fdo_csidx_main
        ON dbo.fdo_holder (fdo_holder_id);

    EXEC dbo.fdo_expect
        @test_name = N'columnstore index by name',
        @search_value = N'fdo_csidx_main',
        @pass_method = N'index',
        @search_database = N'fdo_main',
        @expect_database = N'fdo_main',
        @expect_object = N'fdo_csidx_main',
        @expect_kind = N'INDEX', @expect_type = N'INDEX',
        @expect_object_type = N'Nonclustered columnstore index',
        @expect_parent = N'fdo_holder';

    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'columnstore', N'created', NULL);
END TRY
BEGIN CATCH
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'columnstore', N'skipped', ERROR_MESSAGE());
END CATCH;
GO

/* Shipped extended procedure, when the catalog exposes it. */
IF EXISTS (
    SELECT 1
    FROM master.sys.objects
    WHERE name = N'xp_cmdshell'
      AND type = N'X'
)
BEGIN
    EXEC dbo.fdo_expect
        @test_name = N'extended procedure when included',
        @search_value = N'xp_cmdshell',
        @pass_method = N'object',
        @object_type_filter = N'X',
        @search_database = N'master',
        @include_system = 1,
        @expect_database = N'master',
        @expect_object = N'xp_cmdshell',
        @expect_kind = N'PROCEDURE', @expect_type = N'EXTENDED_STORED_PROCEDURE',
        @expect_object_type = N'Extended stored procedure';
END
ELSE
BEGIN
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'extended_procedure', N'skipped', N'xp_cmdshell is not visible in sys.objects.');
END;
GO

DECLARE @cjk nvarchar(128) = N'fdo_' + NCHAR(21517) + NCHAR(23383);
DECLARE @cafe nvarchar(128) = N'fdo_caf' + NCHAR(233);

EXEC dbo.fdo_expect @test_name = N'table by name', @search_value = N'fdo_table_main', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_table_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_object_type = N'User table', @expect_match = N'name', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'table by pattern', @search_value = N'table_main', @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_table_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_match = N'name';
EXEC dbo.fdo_expect @test_name = N'view by name', @search_value = N'fdo_view_main', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_view_main', @expect_kind = N'VIEW', @expect_type = N'VIEW', @expect_object_type = N'View', @expect_match = N'name', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'view friendly filter', @search_value = N'fdo_view_main', @pass_method = N'object', @object_type_filter = N'view', @search_database = N'fdo_main', @expect_object = N'fdo_view_main', @expect_kind = N'VIEW', @expect_type = N'VIEW', @expect_database = N'fdo_main', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'view code filter excludes table', @search_value = N'fdo_view_main', @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_object = N'fdo_view_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'procedure by name', @search_value = N'fdo_proc_main', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_proc_main', @expect_kind = N'PROCEDURE', @expect_type = N'SQL_STORED_PROCEDURE', @expect_object_type = N'Stored procedure', @expect_match = N'name', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'module token hits body', @search_value = N'fdo_module_token_body', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_proc_body', @expect_kind = N'PROCEDURE', @expect_type = N'SQL_STORED_PROCEDURE', @expect_match = N'definition', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'module token misses other proc', @search_value = N'fdo_module_token_body', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_proc_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'scalar function', @search_value = N'fdo_fn_scalar', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_fn_scalar', @expect_kind = N'FUNCTION', @expect_type = N'SQL_SCALAR_FUNCTION', @expect_object_type = N'Scalar function', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'inline function', @search_value = N'fdo_fn_inline', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_fn_inline', @expect_kind = N'FUNCTION', @expect_type = N'SQL_INLINE_TABLE_VALUED_FUNCTION', @expect_object_type = N'Inline table-valued function', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'tvf', @search_value = N'fdo_fn_tvf', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_fn_tvf', @expect_kind = N'FUNCTION', @expect_type = N'SQL_TABLE_VALUED_FUNCTION', @expect_object_type = N'Multi-statement table-valued function', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'function filter is all three', @search_value = N'fdo_fn_', @pass_method = N'object', @object_type_filter = N'function', @search_database = N'fdo_main', @expect_object = N'fdo_fn_scalar', @expect_kind = N'FUNCTION', @expect_type = N'SQL_SCALAR_FUNCTION';
EXEC dbo.fdo_expect @test_name = N'function filter includes inline', @search_value = N'fdo_fn_', @pass_method = N'object', @object_type_filter = N'function', @search_database = N'fdo_main', @expect_object = N'fdo_fn_inline', @expect_kind = N'FUNCTION', @expect_type = N'SQL_INLINE_TABLE_VALUED_FUNCTION';
EXEC dbo.fdo_expect @test_name = N'function filter includes tvf', @search_value = N'fdo_fn_', @pass_method = N'object', @object_type_filter = N'function', @search_database = N'fdo_main', @expect_object = N'fdo_fn_tvf', @expect_kind = N'FUNCTION', @expect_type = N'SQL_TABLE_VALUED_FUNCTION';
EXEC dbo.fdo_expect @test_name = N'FN code is scalar only', @search_value = N'fdo_fn_', @pass_method = N'object', @object_type_filter = N'FN', @search_database = N'fdo_main', @expect_object = N'fdo_fn_scalar', @expect_kind = N'FUNCTION', @expect_type = N'SQL_SCALAR_FUNCTION';
EXEC dbo.fdo_expect @test_name = N'FN code excludes inline', @search_value = N'fdo_fn_', @pass_method = N'object', @object_type_filter = N'FN', @search_database = N'fdo_main', @expect_object = N'fdo_fn_inline', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'dml trigger', @search_value = N'fdo_trg_dml', @pass_method = N'trigger', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_trg_dml', @expect_kind = N'TRIGGER', @expect_type = N'SQL_TRIGGER', @expect_object_type = N'DML trigger', @expect_parent = N'fdo_table_main', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'database ddl trigger', @search_value = N'fdo_trg_ddl', @pass_method = N'trigger', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_trg_ddl', @expect_kind = N'TRIGGER', @expect_type = N'DATABASE_DDL_TRIGGER', @expect_object_type = N'Database DDL trigger', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'ddl body token', @search_value = N'fdo_ddl_body_token', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_trg_ddl', @expect_kind = N'TRIGGER', @expect_type = N'DATABASE_DDL_TRIGGER', @expect_match = N'definition', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'TR code excludes ddl trigger', @search_value = N'fdo_trg_ddl', @pass_method = N'object', @object_type_filter = N'TR', @search_database = N'fdo_main', @expect_object = N'fdo_trg_ddl', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'synonym', @search_value = N'fdo_synonym_main', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_synonym_main', @expect_kind = N'SYNONYM', @expect_type = N'SYNONYM', @expect_object_type = N'Synonym', @expect_detail_like = N'%fdo_table_main%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'sequence', @search_value = N'fdo_seq_main', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_seq_main', @expect_kind = N'SEQUENCE', @expect_type = N'SEQUENCE_OBJECT', @expect_object_type = N'Sequence', @expect_detail_like = N'%int%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'alias type', @search_value = N'fdo_alias_int', @pass_method = N'type', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_alias_int', @expect_kind = N'TYPE', @expect_type = N'ALIAS_TYPE', @expect_object_type = N'Alias type', @expect_detail_like = N'%int%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'table type', @search_value = N'fdo_table_type', @pass_method = N'type', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_table_type', @expect_kind = N'TYPE', @expect_type = N'TABLE_TYPE', @expect_object_type = N'Table type', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'schema', @search_value = N'fdo_schema_main', @pass_method = N'schema', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'fdo_schema_main', @expect_object = N'fdo_schema_main', @expect_kind = N'SCHEMA', @expect_type = N'SCHEMA', @expect_object_type = N'Schema', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'schema-scoped table', @search_value = N'fdo_schema_table', @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'fdo_schema_main', @expect_object = N'fdo_schema_table', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'index', @search_value = N'fdo_idx_main', @pass_method = N'index', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_idx_main', @expect_kind = N'INDEX', @expect_type = N'INDEX', @expect_object_type = N'Nonclustered index', @expect_parent = N'fdo_table_main', @expect_parent_kind = N'TABLE', @expect_detail_like = N'%fdo_name%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'index filter text', @search_value = N'fdo_idx_main', @pass_method = N'index', @search_database = N'fdo_main', @expect_object = N'fdo_idx_main', @expect_detail_like = N'%NOT NULL%', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'index method skips the table', @search_value = N'fdo_idx_main', @pass_method = N'index', @search_database = N'fdo_main', @expect_object = N'fdo_table_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'primary key', @search_value = N'fdo_pk_main', @pass_method = N'constraint', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_pk_main', @expect_kind = N'CONSTRAINT', @expect_type = N'PRIMARY_KEY_CONSTRAINT', @expect_object_type = N'Primary key', @expect_parent = N'fdo_table_main', @expect_detail_like = N'%CLUSTERED%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'foreign key', @search_value = N'fdo_fk_main', @pass_method = N'constraint', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_fk_main', @expect_kind = N'CONSTRAINT', @expect_type = N'FOREIGN_KEY_CONSTRAINT', @expect_object_type = N'Foreign key', @expect_parent = N'fdo_child', @expect_detail_like = N'%fdo_table_main%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'unique constraint', @search_value = N'fdo_uq_main', @pass_method = N'object', @object_type_filter = N'UQ', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_uq_main', @expect_kind = N'CONSTRAINT', @expect_type = N'UNIQUE_CONSTRAINT', @expect_object_type = N'Unique constraint', @expect_parent = N'fdo_table_main', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'check by name', @search_value = N'fdo_ck_main', @pass_method = N'constraint', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_ck_main', @expect_kind = N'CONSTRAINT', @expect_type = N'CHECK_CONSTRAINT', @expect_object_type = N'Check constraint', @expect_parent = N'fdo_table_main', @expect_match = N'name', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'check by definition', @search_value = N'987654321', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_ck_main', @expect_kind = N'CONSTRAINT', @expect_type = N'CHECK_CONSTRAINT', @expect_match = N'definition';
EXEC dbo.fdo_expect @test_name = N'default by definition', @search_value = N'fdo_df_token', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_df_main', @expect_kind = N'CONSTRAINT', @expect_type = N'DEFAULT_CONSTRAINT', @expect_object_type = N'Default constraint', @expect_match = N'definition';
EXEC dbo.fdo_expect @test_name = N'statistic', @search_value = N'fdo_stat_main', @pass_method = N'statistic', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_stat_main', @expect_kind = N'STATISTIC', @expect_type = N'STATISTIC', @expect_object_type = N'Statistic', @expect_parent = N'fdo_table_main', @expect_detail_like = N'%fdo_name%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'xml schema collection', @search_value = N'fdo_xml_schema', @pass_method = N'xml_schema', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_xml_schema', @expect_kind = N'XML_SCHEMA', @expect_type = N'XML_SCHEMA_COLLECTION', @expect_object_type = N'XML schema collection', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'partition function', @search_value = N'fdo_pf_main', @pass_method = N'partition', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_pf_main', @expect_kind = N'PARTITION', @expect_type = N'PARTITION_FUNCTION', @expect_object_type = N'Partition function', @expect_detail_like = N'%RANGE LEFT%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'partition scheme', @search_value = N'fdo_ps_main', @pass_method = N'partition', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_ps_main', @expect_kind = N'PARTITION', @expect_type = N'PARTITION_SCHEME', @expect_object_type = N'Partition scheme', @expect_detail_like = N'%fdo_pf_main%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'message type', @search_value = N'fdo_msg_main', @pass_method = N'broker', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_msg_main', @expect_kind = N'BROKER', @expect_type = N'MESSAGE_TYPE', @expect_object_type = N'Service Broker message type', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'contract', @search_value = N'fdo_contract_main', @pass_method = N'broker', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_contract_main', @expect_kind = N'BROKER', @expect_type = N'SERVICE_CONTRACT', @expect_object_type = N'Service Broker contract', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'queue', @search_value = N'fdo_queue_main', @pass_method = N'broker', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_queue_main', @expect_kind = N'BROKER', @expect_type = N'SERVICE_QUEUE', @expect_object_type = N'Service Broker queue', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'service', @search_value = N'fdo_service_main', @pass_method = N'broker', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_service_main', @expect_kind = N'BROKER', @expect_type = N'SERVICE', @expect_object_type = N'Service Broker service', @expect_detail_like = N'%fdo_queue_main%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'route', @search_value = N'fdo_route_main', @pass_method = N'broker', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_route_main', @expect_kind = N'BROKER', @expect_type = N'ROUTE', @expect_object_type = N'Service Broker route', @expect_detail_like = N'%LOCAL%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'node table', @search_value = N'fdo_node', @pass_method = N'object', @object_type_filter = N'table', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_node', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_detail_like = N'NODE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'edge table', @search_value = N'fdo_edge', @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_edge', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_detail_like = N'EDGE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'column int', @search_value = N'fdo_id', @pass_method = N'column', @column_type_filter = N'int', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_id', @expect_kind = N'COLUMN', @expect_type = N'TABLE_COLUMN', @expect_object_type = N'Table column', @expect_parent = N'fdo_table_main', @expect_parent_kind = N'TABLE', @expect_detail_like = N'int', @expect_match = N'name';
EXEC dbo.fdo_expect @test_name = N'column integer alias', @search_value = N'fdo_id', @pass_method = N'column', @column_type_filter = N'integer', @search_database = N'fdo_main', @expect_object = N'fdo_id', @expect_parent = N'fdo_table_main', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'nvarchar(50)', @search_value = N'fdo_name', @pass_method = N'column', @column_type_filter = N'nvarchar(50)', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_name', @expect_parent = N'fdo_table_main', @expect_detail_like = N'nvarchar(50)', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'nvarchar(max) misses nvarchar(50)', @search_value = N'fdo_name', @pass_method = N'column', @column_type_filter = N'nvarchar(max)', @search_database = N'fdo_main', @expect_object = N'fdo_name', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'nvarchar(max)', @search_value = N'fdo_notes', @pass_method = N'column', @column_type_filter = N'nvarchar(max)', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_notes', @expect_detail_like = N'nvarchar(max)', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'national character varying(50)', @search_value = N'fdo_name', @pass_method = N'column', @column_type_filter = N'national character varying(50)', @search_database = N'fdo_main', @expect_object = N'fdo_name', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'decimal(10,2)', @search_value = N'fdo_amount', @pass_method = N'column', @column_type_filter = N'decimal(10,2)', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_amount', @expect_detail_like = N'decimal(10,2)', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'decimal(12,2) misses', @search_value = N'fdo_amount', @pass_method = N'column', @column_type_filter = N'decimal(12,2)', @search_database = N'fdo_main', @expect_object = N'fdo_amount', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'datetime2(3)', @search_value = N'fdo_when', @pass_method = N'column', @column_type_filter = N'datetime2(3)', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_when', @expect_detail_like = N'datetime2(3)', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'alias column by type name', @search_value = N'fdo_alias', @pass_method = N'column', @column_type_filter = N'fdo_alias_int', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_alias', @expect_detail_like = N'%fdo_alias_int%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'alias column also matches base int', @search_value = N'fdo_alias', @pass_method = N'column', @column_type_filter = N'int', @search_database = N'fdo_main', @expect_object = N'fdo_alias', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'int filter misses alias-only request', @search_value = N'fdo_id', @pass_method = N'column', @column_type_filter = N'fdo_alias_int', @search_database = N'fdo_main', @expect_object = N'fdo_id', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'unknown column type finds nothing', @search_value = N'fdo_id', @pass_method = N'column', @column_type_filter = N'not_a_real_type', @search_database = N'fdo_main', @expect_count = 0;
EXEC dbo.fdo_expect @test_name = N'computed column definition', @search_value = N'135791357', @pass_method = N'column', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_computed', @expect_parent = N'fdo_table_main', @expect_match = N'definition', @expect_detail_like = N'%computed%';
EXEC dbo.fdo_expect @test_name = N'percent column name', @search_value = N'col%name', @pass_method = N'column', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_col%name', @expect_parent = N'fdo_table_main', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'percent column does not match fdo_id', @search_value = N'col%name', @pass_method = N'column', @search_database = N'fdo_main', @expect_object = N'fdo_id', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'table type column', @search_value = N'fdo_tt_col', @pass_method = N'column', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_tt_col', @expect_parent = N'fdo_table_type', @expect_parent_kind = N'TYPE', @expect_kind = N'COLUMN', @expect_type = N'TABLE_TYPE_COLUMN', @expect_object_type = N'Table type column';
EXEC dbo.fdo_expect @test_name = N'tvf column', @search_value = N'fdo_tvf_col', @pass_method = N'column', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_tvf_col', @expect_parent = N'fdo_fn_tvf', @expect_parent_kind = N'FUNCTION', @expect_kind = N'COLUMN', @expect_type = N'FUNCTION_COLUMN', @expect_object_type = N'Function column';
EXEC dbo.fdo_expect @test_name = N'object type filter does not hide columns', @search_value = N'fdo_shared_token', @pass_method = N'object;column', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_object = N'fdo_shared_token', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'object type filter still returns the column', @search_value = N'fdo_shared_token', @pass_method = N'object;column', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_object = N'fdo_shared_token', @expect_kind = N'COLUMN', @expect_type = N'TABLE_COLUMN', @expect_parent = N'fdo_holder', @expect_parent_kind = N'TABLE', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'object method alone skips columns', @search_value = N'fdo_only_column_zzz', @pass_method = N'object', @search_database = N'fdo_main', @expect_count = 0;
EXEC dbo.fdo_expect @test_name = N'legacy metod spelling finds column', @search_value = N'fdo_only_column_zzz', @pass_metod = N'column', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_only_column_zzz', @expect_kind = N'COLUMN', @expect_type = N'TABLE_COLUMN', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'method overrides metod', @search_value = N'fdo_only_column_zzz', @pass_method = N'object', @pass_metod = N'column', @search_database = N'fdo_main', @expect_count = 0;
EXEC dbo.fdo_expect @test_name = N'mixed case comma method', @search_value = N'fdo_only_column_zzz', @pass_method = N'Column, Object', @search_database = N'fdo_main', @expect_object = N'fdo_only_column_zzz', @expect_kind = N'COLUMN', @expect_type = N'TABLE_COLUMN', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'default method finds table', @search_value = N'fdo_table_main', @omit_methods = 1, @search_database = N'fdo_main', @expect_object = N'fdo_table_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'default method finds column', @search_value = N'fdo_only_column_zzz', @omit_methods = 1, @search_database = N'fdo_main', @expect_object = N'fdo_only_column_zzz', @expect_kind = N'COLUMN', @expect_type = N'TABLE_COLUMN', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'default method finds job', @search_value = N'fdo_job_main', @omit_methods = 1, @search_database = N'fdo_main', @expect_database = N'msdb', @expect_object = N'fdo_job_main', @expect_kind = N'JOB', @expect_type = N'JOB', @expect_object_type = N'SQL Agent job', @expect_match = N'name';
EXEC dbo.fdo_expect @test_name = N'job by command', @search_value = N'fdo_job_command_token', @pass_method = N'job', @search_database = N'fdo_main', @expect_database = N'msdb', @expect_object = N'fdo_job_main', @expect_kind = N'JOB', @expect_type = N'JOB', @expect_parent = N'fdo_step_main', @expect_match = N'command', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'job by step', @search_value = N'fdo_step_main', @pass_method = N'job', @expect_database = N'msdb', @expect_object = N'fdo_job_main', @expect_parent = N'fdo_step_main', @expect_match = N'step_name', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'sql user', @search_value = N'fdo_user_main', @pass_method = N'user', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_user_main', @expect_kind = N'USER', @expect_type = N'SQL_USER', @expect_object_type = N'SQL user', @expect_detail_like = N'%fdo_role_main%', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'user permission', @search_value = N'fdo_user_main', @pass_method = N'user', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_user_main', @expect_kind = N'PERMISSION', @expect_type = N'PERMISSION', @expect_object_type = N'Permission', @expect_parent = N'fdo_table_main', @expect_detail_like = N'%SELECT%';
EXEC dbo.fdo_expect @test_name = N'permission method skips principal row', @search_value = N'fdo_user_main', @pass_method = N'permission', @search_database = N'fdo_main', @expect_object = N'fdo_user_main', @expect_type = N'SQL_USER', @absent = 1, @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'permission method returns grant', @search_value = N'fdo_user_main', @pass_method = N'permission', @search_database = N'fdo_main', @expect_object = N'fdo_user_main', @expect_kind = N'PERMISSION', @expect_type = N'PERMISSION', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'object method skips users', @search_value = N'fdo_user_main', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_user_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'role', @search_value = N'fdo_role_main', @pass_method = N'user', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_role_main', @expect_kind = N'ROLE', @expect_type = N'DATABASE_ROLE', @expect_object_type = N'Database role', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'application role', @search_value = N'fdo_approle_main', @pass_method = N'user', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_approle_main', @expect_kind = N'ROLE', @expect_type = N'APPLICATION_ROLE', @expect_object_type = N'Application role', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'certificate user', @search_value = N'fdo_cert_user', @pass_method = N'user', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_cert_user', @expect_kind = N'USER', @expect_type = N'CERTIFICATE_MAPPED_USER', @expect_object_type = N'Certificate-mapped user', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'user is database scoped', @search_value = N'fdo_user_main', @pass_method = N'user', @search_database = N'fdo_other', @expect_object = N'fdo_user_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'sql login from master', @search_value = N'fdo_login_main', @pass_method = N'user', @search_database = N'master', @expect_database_null = 1, @expect_object = N'fdo_login_main', @expect_kind = N'USER', @expect_type = N'SQL_LOGIN', @expect_object_type = N'SQL login', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'login hidden when master is not searched', @search_value = N'fdo_login_main', @pass_method = N'user', @search_database = N'fdo_main', @expect_object = N'fdo_login_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'server trigger from master', @search_value = N'fdo_trg_server', @pass_method = N'trigger', @search_database = N'master', @expect_database_null = 1, @expect_object = N'fdo_trg_server', @expect_kind = N'TRIGGER', @expect_type = N'SERVER_DDL_TRIGGER', @expect_object_type = N'Server DDL trigger', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'server trigger body', @search_value = N'fdo_server_body_token', @pass_method = N'trigger', @search_database = N'master', @expect_database_null = 1, @expect_object = N'fdo_trg_server', @expect_match = N'definition';
EXEC dbo.fdo_expect @test_name = N'server trigger not in a user database filter', @search_value = N'fdo_trg_server', @pass_method = N'trigger', @search_database = N'fdo_main', @expect_object = N'fdo_trg_server', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'only in main', @search_value = N'fdo_only_main', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_only_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'only in main hidden from other', @search_value = N'fdo_only_main', @pass_method = N'object', @search_database = N'fdo_other', @expect_object = N'fdo_only_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'only in other', @search_value = N'fdo_only_other', @pass_method = N'object', @search_database = N'fdo_other', @expect_database = N'fdo_other', @expect_object = N'fdo_only_other', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'only in other hidden from main', @search_value = N'fdo_only_other', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_only_other', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'semicolon database list', @search_value = N'fdo_only_other', @pass_method = N'object', @search_database = N'fdo_main;fdo_other', @expect_database = N'fdo_other', @expect_object = N'fdo_only_other', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE';
EXEC dbo.fdo_expect @test_name = N'comma database list', @search_value = N'fdo_only_main', @pass_method = N'object', @search_database = N'fdo_other,fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_only_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE';
EXEC dbo.fdo_expect @test_name = N'bracketed database name', @search_value = N'fdo_only_main', @pass_method = N'object', @search_database = N'[fdo_main]', @expect_database = N'fdo_main', @expect_object = N'fdo_only_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE';
EXEC dbo.fdo_expect @test_name = N'unfiltered database search still finds other', @search_value = N'fdo_only_other', @pass_method = N'object', @expect_database = N'fdo_other', @expect_object = N'fdo_only_other', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE';
EXEC dbo.fdo_expect @test_name = N'weird database name', @search_value = N'fdo_inside_weird', @pass_method = N'object', @search_database = N'fdo_weird]name', @expect_database = N'fdo_weird]name', @expect_object = N'fdo_inside_weird', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'bracket in object name', @search_value = N'fdo_brack]et', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_brack]et', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'quote in object name', @search_value = N'fdo_quo''te', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_quo''te', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'literal percent and underscore', @search_value = N'100%_off', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_100%_off', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'literal percent does not match underscore wildcard', @search_value = N'100%_off', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_100X_off', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'literal percent-underscore token', @search_value = N'fdo_%literal', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_%literal', @expect_database = N'fdo_main', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'literal percent-underscore does not match everything', @search_value = N'fdo_%literal', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_table_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'space in object name', @search_value = N'fdo space name', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo space name', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'character class is literal', @search_value = N'[odd]', @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_[odd]', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'character class does not match other tables', @search_value = N'[odd]', @pass_method = N'object', @search_database = N'fdo_main', @expect_object = N'fdo_table_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'unicode cjk', @search_value = @cjk, @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = @cjk, @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'unicode cafe', @search_value = @cafe, @pass_method = N'object', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = @cafe, @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'ci database matches different case', @search_value = N'fdo_casetable', @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_CaseTable', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE';
EXEC dbo.fdo_expect @test_name = N'cs database rejects different case', @search_value = N'fdo_casetable', @pass_method = N'object', @search_database = N'fdo_cs', @expect_object = N'fdo_CaseTable', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'cs database matches exact case', @search_value = N'fdo_CaseTable', @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_cs', @expect_database = N'fdo_cs', @expect_object = N'fdo_CaseTable', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_match = N'name', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'null search lists the table', @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_object = N'fdo_table_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_match = N'catalog', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'empty search lists the table', @empty_search = 1, @pass_method = N'object', @object_type_filter = N'U', @search_database = N'fdo_main', @expect_object = N'fdo_table_main', @expect_kind = N'TABLE', @expect_type = N'USER_TABLE', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'no matches', @search_value = N'fdo_absolutely_missing_zz', @pass_method = N'all', @search_database = N'fdo_main', @expect_count = 0;
EXEC dbo.fdo_expect @test_name = N'injection text does not match', @search_value = N'''; DROP TABLE dbo.fdo_table_main;--', @pass_method = N'all', @search_database = N'fdo_main', @expect_count = 0;
EXEC dbo.fdo_expect @test_name = N'unfiltered schemas include the user schema', @pass_method = N'schema', @search_database = N'fdo_main', @expect_object = N'fdo_schema_main', @expect_kind = N'SCHEMA', @expect_type = N'SCHEMA', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'unfiltered schemas include dbo', @pass_method = N'schema', @search_database = N'fdo_main', @expect_object = N'dbo', @expect_kind = N'SCHEMA', @expect_type = N'SCHEMA', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'unfiltered schemas hide sys', @pass_method = N'schema', @search_database = N'fdo_main', @expect_object = N'sys', @expect_type = N'SCHEMA', @absent = 1, @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'explicit search finds sys schema', @search_value = N'sys', @pass_method = N'schema', @search_database = N'fdo_main', @expect_object = N'sys', @expect_kind = N'SCHEMA', @expect_type = N'SCHEMA', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'include_system lists sys schema', @pass_method = N'schema', @search_database = N'fdo_main', @include_system = 1, @expect_object = N'sys', @expect_kind = N'SCHEMA', @expect_type = N'SCHEMA', @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'unfiltered users hide dbo', @pass_method = N'user', @search_database = N'fdo_main', @expect_object = N'dbo', @expect_type = N'SQL_USER', @absent = 1, @expect_database = N'fdo_main';
EXEC dbo.fdo_expect @test_name = N'include_system lists dbo', @pass_method = N'user', @search_database = N'fdo_main', @include_system = 1, @expect_object = N'dbo', @expect_type = N'SQL_USER', @expect_kind = N'USER', @expect_database = N'fdo_main';

/* Column type alone must not list tables, jobs, or other columns. */
EXEC dbo.fdo_expect @test_name = N'smallmoney alone returns the column', @omit_methods = 1, @column_type_filter = N'smallmoney', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'fdo_price', @expect_kind = N'COLUMN', @expect_type = N'TABLE_COLUMN', @expect_object_type = N'Table column', @expect_parent = N'fdo_table_main', @expect_parent_kind = N'TABLE', @expect_detail_like = N'smallmoney', @expect_match = N'data_type';
EXEC dbo.fdo_expect @test_name = N'smallmoney alone hides the table', @omit_methods = 1, @column_type_filter = N'smallmoney', @expect_object = N'fdo_table_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'smallmoney alone hides the job', @omit_methods = 1, @column_type_filter = N'smallmoney', @expect_object = N'fdo_job_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'smallmoney alone hides int columns', @omit_methods = 1, @column_type_filter = N'smallmoney', @expect_object = N'fdo_id', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'smallmoney in one database', @omit_methods = 1, @column_type_filter = N'smallmoney', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_price', @expect_kind = N'COLUMN', @expect_type = N'TABLE_COLUMN', @expect_parent_kind = N'TABLE', @expect_detail_like = N'smallmoney', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'column type plus name', @search_value = N'fdo_price', @omit_methods = 1, @column_type_filter = N'smallmoney', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_price', @expect_type = N'TABLE_COLUMN', @expect_kind = N'COLUMN', @expect_parent_kind = N'TABLE', @expect_match = N'name', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'column type plus table name hides the table', @search_value = N'fdo_table_main', @omit_methods = 1, @column_type_filter = N'smallmoney', @search_database = N'fdo_main', @expect_count = 0;
EXEC dbo.fdo_expect @test_name = N'object type alone lists tables', @omit_methods = 1, @object_type_filter = N'U', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_table_main', @expect_type = N'USER_TABLE', @expect_kind = N'TABLE', @only_result_kind = N'TABLE';
EXEC dbo.fdo_expect @test_name = N'object type alone hides columns', @omit_methods = 1, @object_type_filter = N'U', @search_database = N'fdo_main', @expect_object = N'fdo_id', @expect_type = N'TABLE_COLUMN', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'object type alone hides jobs', @omit_methods = 1, @object_type_filter = N'U', @search_database = N'fdo_main', @expect_object = N'fdo_job_main', @absent = 1;
EXEC dbo.fdo_expect @test_name = N'explicit column method plus smallmoney', @pass_method = N'column', @column_type_filter = N'smallmoney', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_price', @expect_type = N'TABLE_COLUMN', @expect_kind = N'COLUMN', @expect_parent_kind = N'TABLE', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'explicit column method plus name and type', @search_value = N'price', @pass_method = N'column', @column_type_filter = N'smallmoney', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_price', @expect_kind = N'COLUMN', @expect_count = 1;
EXEC dbo.fdo_expect @test_name = N'view column is labelled as a view column', @search_value = N'fdo_name', @pass_method = N'column', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'fdo_name', @expect_parent = N'fdo_view_main', @expect_parent_kind = N'VIEW', @expect_kind = N'COLUMN', @expect_type = N'VIEW_COLUMN', @expect_object_type = N'View column';
EXEC dbo.fdo_expect @test_name = N'smallmoney output parameter', @omit_methods = 1, @column_type_filter = N'smallmoney', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_schema = N'dbo', @expect_object = N'@fdo_out_price', @expect_parent = N'fdo_proc_params', @expect_parent_kind = N'PROCEDURE', @expect_kind = N'PARAMETER', @expect_type = N'OUTPUT_PARAMETER', @expect_object_type = N'Output parameter', @expect_detail_like = N'%smallmoney%output%';
EXEC dbo.fdo_expect @test_name = N'int input parameter', @omit_methods = 1, @column_type_filter = N'int', @search_value = N'@fdo_in_id', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'@fdo_in_id', @expect_parent = N'fdo_proc_params', @expect_parent_kind = N'PROCEDURE', @expect_kind = N'PARAMETER', @expect_type = N'INPUT_PARAMETER', @expect_object_type = N'Input parameter';
EXEC dbo.fdo_expect @test_name = N'scalar function input parameter', @omit_methods = 1, @column_type_filter = N'int', @search_value = N'@n', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'@n', @expect_parent = N'fdo_fn_scalar', @expect_parent_kind = N'FUNCTION', @expect_kind = N'PARAMETER', @expect_type = N'INPUT_PARAMETER';
EXEC dbo.fdo_expect @test_name = N'scalar function return value', @omit_methods = 1, @column_type_filter = N'int', @search_value = N'fdo_fn_scalar', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'(return)', @expect_parent = N'fdo_fn_scalar', @expect_parent_kind = N'FUNCTION', @expect_kind = N'PARAMETER', @expect_type = N'RETURN_VALUE', @expect_object_type = N'Return value', @expect_match = N'parent';
EXEC dbo.fdo_expect @test_name = N'table type parameter', @omit_methods = 1, @column_type_filter = N'fdo_table_type', @search_database = N'fdo_main', @expect_database = N'fdo_main', @expect_object = N'@fdo_tvp', @expect_parent = N'fdo_proc_params', @expect_parent_kind = N'PROCEDURE', @expect_kind = N'PARAMETER', @expect_type = N'INPUT_PARAMETER', @expect_detail_like = N'%fdo_table_type%';
EXEC dbo.fdo_expect @test_name = N'old column data type alias still finds parameters', @omit_methods = 1, @column_type_filter = N'smallmoney', @search_database = N'fdo_main', @expect_object = N'@fdo_out_price', @expect_kind = N'PARAMETER';
GO

/* Record supported types this image cannot create, so the run log stays honest. */
IF NOT EXISTS (SELECT 1 FROM dbo.fdo_feature_log WHERE feature = N'clr')
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'clr', N'skipped', N'CLR assemblies, aggregates, and CLR procedures were not created. clr strict security rejects an unsigned assembly, and this suite does not compile or sign a DLL.');
IF NOT EXISTS (SELECT 1 FROM dbo.fdo_feature_log WHERE feature = N'external_table')
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'external_table', N'skipped', N'External tables need PolyBase and an external data source, which this image does not provide.');
IF NOT EXISTS (SELECT 1 FROM dbo.fdo_feature_log WHERE feature = N'replication_filter')
    INSERT INTO dbo.fdo_feature_log (feature, status, detail)
    VALUES (N'replication_filter', N'skipped', N'Replication filter procedures are not created without replication.');
GO
